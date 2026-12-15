# Murim Idle - Roblox Cultivation Game

A Chinese murim-themed idle game built with Rojo for Roblox.

## Project Structure

```
murim-idle-roblox/
├── src/
│   ├── ReplicatedStorage/
│   │   └── Shared/              # Shared modules (Realms, Remotes, UITheme)
│   ├── ServerScriptService/     # Server-side logic (CultivationService)
│   └── StarterPlayer/
│       └── StarterPlayerScripts/ # Client-side UI (CultivationHUD)
├── default.project.json          # Rojo project configuration
├── rokit.toml                    # Tool dependencies (Rojo, StyLua, Selene)
└── .github/workflows/ci.yml      # CI pipeline
```

## Getting Started

### Prerequisites

- [Roblox Studio](https://www.roblox.com/create)
- [Rokit](https://github.com/rojo-rbx/rokit) (tool manager)

### Installation

1. Clone this repository:
   ```bash
   git clone https://github.com/yibinzhenna/murim-idle-roblox.git
   cd murim-idle-roblox
   ```

2. Install tools with Rokit:
   ```bash
   rokit install
   ```

### Running the Project

1. Start the Rojo server:
   ```bash
   rojo serve
   ```

2. In Roblox Studio:
   - Install the [Rojo plugin](https://create.roblox.com/marketplace/asset/13916111004/Rojo) if not already installed
   - Open a new place or existing place
   - Click the **Rojo** button in the toolbar
   - Click **Connect** (default port 34872)
   - Click **Sync In** to load the project

3. Press **Play** to test the game!

### Building

To build a standalone `.rbxlx` file:

```bash
rojo build -o murim-idle.rbxlx
```

## Development

### Formatting

Format code with StyLua:

```bash
stylua src/
```

### Linting

Lint code with Selene:

```bash
selene src/
```

### CI

GitHub Actions automatically runs on PRs:
- Builds the project with Rojo
- Checks formatting with StyLua
- Lints code with Selene

## Gameplay

### Qi Cultivation System

- **Passive Qi Generation**: Automatically gain Qi over time based on your current realm
- **Meditation**: Toggle meditation for bonus Qi generation
- **Realm Breakthrough**: Advance to higher realms when you've accumulated enough Qi

### Prologue Cinematic & Act I "Hidden Dragon"

- New players open on a ~23s client-only cinematic (`StarterPlayerScripts/PrologueCinematic.luau`) told as four ink paintings on silk: ink drops bloom into the Azure Dragon palace, Crown Prince Long Tianyu is betrayed at his coming-of-age toast, the painting tears onto a crimson sky, a jade light carries him into a new life, and 江湖傳說 slams in. Each panel carries a red seal and a vertical verse, and its scenery sits in three planes that drift a few pixels apart for restrained parallax. It is drawn from Frames, gradients and tweens; `Shared/PrologueArt.luau` can name a rights-cleared backdrop image per panel, and without one the painted fallback ships. It honours the `ReduceMotion` attribute, and plays once: returning players (`prologueCompleted`, or `OnboardingStep` > 0) never see it. No save keys are involved.
- Beats, timings, subtitles and sound hooks are data in `Shared/PrologueTimeline.luau`, a pure state machine tested headless by `lune run tools/verify/prologue.luau`. The six `prologue_*` cues in `AudioConfig` are silent (`"0"`) until real asset ids are pasted in.
- Skipping is the house hold-to-skip plaque (`StarterPlayerScripts/SkipPlaque.luau`, 跳過, 1s hold) shared by the cinematic, the prologue dialogue and Storyline scenes.
- Elder Shen then finds the servant boy, and Lin Mei and General Wei answer a free, one-time Tutorial 10x Summon that guarantees all three as companions
- Companions add a flat Qi bonus on top of your best manual
- Act I of the Storyline (`Shared/StorylineActI.luau`, seven chapters over stages 1-10) follows the reborn prince from the servants' yard to the sect bully Zhao Kun, Enforcer Tie Heng and his rival Bai Wuchen. Lines carry a speaker, a `sprite` or placeholder `portrait` key and a side; `StorylineDialogue` shows them on a parchment scroll with a nameplate and portrait slot. Every Storyline boss in Acts I-III has its own code-authored pixel sprite in `Shared/BossSprites.luau` under its boss id (40x48 palette grids drawn with Frames, no asset ids) and a hanzi epithet, and `BossEntrance` plays a short, tap-skippable nameplate slam before their stages; each act's final boss adds a flourish (blood-lotus petals, bamboo leaves, poison mist). Enemy dialogue lines never fall back to a hero sprite.

### Martial Realms

1. **Qi Condensation I-III**: Early cultivation stages
2. **Foundation Establishment**: Solidify your foundation
3. **Core Formation**: Form your golden core
4. **Nascent Soul**: Birth your nascent soul
5. **Heavenly Tribulation**: Face heavenly trials

## License

MIT

## Story Mode & Economy

- `Shared/StoryActs.luau` — Acts → Episodes story tree; each episode unlocks once the previous one is cleared.
- `Shared/Gear.luau` — per-character gear slots (Weapon, Robe, Talisman, Manual), Coin upgrade costs and power scaling.
- `Shared/Economy.luau` — Gem shop: Coin Pouches, Spirit Stone Bundles, Refinement Scrolls.
- `ServerScriptService/StoryEconomyService.server.luau` — server-authoritative Coins, Gems, story progress, gear and power; remotes live in `ReplicatedStorage.StoryEconomyRemotes`.
- `StarterPlayerScripts/StoryEconomyUI.client.luau` — bottom-left Story / Gear / Shop bar with live Coins and Gems.

Purchased Spirit Stones fire `ServerStorage.StoryEconomyBridge.SpiritStonesGranted` (`player, amount`) so the summon service can credit them.

## Story Stages & Idle Spoils

- `ReplicatedStorage/StageConfig.luau` — idle spoils tuning (8h cap, one mob cycle per minute) and the shared pot math; `StageRemotes.luau` holds the `StageAction` / `StageSync` remotes.
- `ServerScriptService/Stages/StageService.luau` — server-authoritative Story Stage progress, squad level/XP and the idle pot, saved as the optional profile key `stages`. AutoBattleService seeds its squad from it and reports every stage clear, which advances the farm stage.
- `StarterPlayerScripts/IdleSpoilsUI.client.luau` — the top-right 寶 chest button and the Idle Spoils panel with its Collect button (`ActivePanel == "IdleSpoils"`).

Collected Coins go through `ServerStorage.StoryEconomyBridge.GrantCoins` (`player, amount -> boolean`). Each Spirit Iron cache pays out as one idle-wave drop through `GearService.grantArenaRewards`. In Studio, set the ServerScriptService attribute `StudioSimulateOfflineSeconds` to start the idle pot that many seconds old on the next join.
