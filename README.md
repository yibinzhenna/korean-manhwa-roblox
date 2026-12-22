# Korean Manhwa Roblox

A Korean webtoon/manhwa-style crossover idle/battle game built with Rojo for Roblox.

## Game

- **Hub:** “The Tower” / “CROSSOVER HUB” in `src/StarterPlayer/StarterPlayerScripts/TowerUI.client.luau`.
- **Campaign:** `src/ReplicatedStorage/Shared/TowerCampaignConfig.luau` defines 7 crossover worlds with 6 acts each (42 total), ordered by lore power scaling: The Boxer, Lookism, unOrdinary, Eleceed, The Beginning After the End, Omniscient Reader's Viewpoint, Solo Leveling.
- **Roster:** `src/ReplicatedStorage/HeroRoster.luau` defines the live launch/summon roster in `HeroRoster.LaunchHeroes`: 56 heroes with ids spanning `char_0001` through `char_0601`. `HeroRoster.TierByStars` maps stars to D, C, B, A, S, S+; launch heroes have 1–5 stars, and awakenings can reach 6 stars / S+. `HeroRoster.Awakenings` defines 10 awakening paths with ids such as `char_0003_awakened`; awakened heroes are saved under the profile key `awakenedHeroes`.
- **UI:** New screens use `UITheme.Webtoon` tokens in `src/ReplicatedStorage/Shared/UITheme.luau` and opt-in primitives from `src/ReplicatedStorage/Shared/WebtoonPanel.luau`: paper-white and ink-dark panel surfaces, crisp ink borders, hard-offset comic drop shadows, and English webtoon copy.
- **Art:** [art/README.md](art/README.md) proposes a style that is not yet locked: 128×128 native chibi pixel masters (512×512 at 4×), a 108px tall figure, at most 32 opaque colors, a dark charcoal/near-black stepped outline, facing right, and a transparent background.

## Project Structure

```text
korean-manhwa-roblox/
├── art/                         # Art specification
├── src/
│   ├── ReplicatedStorage/       # Shared config/modules, including Shared/
│   ├── ServerScriptService/     # Server systems
│   └── StarterPlayer/
│       └── StarterPlayerScripts/ # Client UI
├── tools/verify/                # Verification scripts
├── default.project.json         # Rojo project configuration
├── rokit.toml                   # Tool versions
└── .github/workflows/ci.yml      # CI pipeline
```

The Rojo project name in `default.project.json` is still `murim-idle`.

## Getting Started

Install [Roblox Studio](https://www.roblox.com/create) and [Rokit](https://github.com/rojo-rbx/rokit), then clone the repository and install tools:

```bash
git clone https://github.com/yibinzhenna/korean-manhwa-roblox.git
cd korean-manhwa-roblox
rokit install
```

`rokit.toml` pins Rojo 7.4.4, StyLua 2.0.2, Lune 0.11.1, and luau-lsp 1.70.1.

Start Rojo, then connect the Rojo plugin in Roblox Studio:

```bash
rojo serve
```

Build a standalone place file:

```bash
rojo build -o build.rbxlx
```

## Development

Format, check formatting, lint, and run strict verification:

```bash
stylua src/
stylua --check src/
selene src/
lune run tools/verify/verify.luau --strict
```

Strict verification checks UITheme keys, requires, the toolchain (including Rojo build, StyLua, Selene, and luau-lsp), headless features, and boot smoke.

The GitHub Actions `build-and-lint` job runs on pull requests and pushes to `main`, in this order:

```bash
rojo build -o build.rbxlx
stylua --check src/
selene src/
lune run tools/verify/verify.luau --strict
```

## License

MIT
