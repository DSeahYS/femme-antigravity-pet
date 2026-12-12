# Femme Antigravity Pet

An offline-first Windows desktop companion for Google Antigravity featuring Femme Soule from *Drunken Goddess Reflux* (*Pukey Goddess Shot Trick*). She sits on your desktop without stealing window focus, reads Antigravity agent lifecycle hooks over localhost loopback, and switches across 79 bundled animations and cutouts (`40` animated GIFs plus `39` transparent renders and cutouts) with GIF-first priority in Mixed mode.

![Femme Antigravity Pet Showcase](docs/images/showcase.png)

## Features

* **Live context and emotion bubbles.** `scripts/hook-bridge.mjs` inspects Antigravity `SessionStart`, `PreInvocation`, `PreToolUse`, `PostToolUse`, and `Stop` events to react to file inspection, planning, coding, build runs, tests, errors, background agents, and prompts.
* **79 bundled clips (GIF-first by default).** Includes `40` transparent and rounded-card animated GIFs (22 7TV community GIFs plus 18 converted official and fan animations), `11` official *Drunken Goddess Reflux* renders and expression sheet crops, `6` chibi cutouts, and `22` expressive and pinup fanart cutouts.
* **Five style filters.** Switch live between `Style: GIF-First Mixed` (weights animated GIFs around 80% when both animated and static clips match the mood), `Style: Animated GIFs Only`, `Style: Chibi & Cute`, `Style: Official & Game`, and `Style: Illustrations & Cutouts`.
* **Smooth high-DPI rendering.** Renders high-resolution illustrations and `4x.gif` loops via `BitmapScalingMode.HighQuality`, honors GIF frame delays cleanly, and supports optional per-clip `renderMode` selection.
* **Respects Quit and Task Manager.** Clicking `Quit` in the right-click menu or ending `FemmePet.exe` in Task Manager prevents hooks from relaunching the pet until you launch `FemmePet.exe` or run `.\build.ps1 -Launch` again.
* **Offline at runtime.** `FemmePet.exe` binds only to `127.0.0.1:47841` with a per-launch 32-character token stored in `%USERPROFILE%\.femme-pet\http-bridge.json`. It makes zero outbound network requests and installs zero global keyboard or mouse hooks (`WH_KEYBOARD_LL` is omitted).
* **Window controls.** Uses `WS_EX_TOOLWINDOW` to stay out of `Alt+Tab`, supports `Win + Alt + F` visibility toggling, includes a synchronized system tray icon, auto-walks along the bottom work area, snaps to screen edges, and hides during true D3D fullscreen apps without false-triggering on Windows Focus Assist (`QUNS_BUSY`).

## Requirements

* Windows 10 or Windows 11 with built-in `.NET Framework 4.x` (`csc.exe`).
* Node.js 18 or newer (`node` in `PATH`) for `scripts/hook-bridge.mjs`.
* Optional: `ffmpeg` on `PATH` only if you re-run `.\build.ps1 -FetchAnimations` to regenerate animated GIFs from scratch (all 79 ready-to-use assets are already bundled in this repository).

## Setup

1. Clone the repository and enter the directory:
   ```powershell
   git clone https://github.com/DSeahYS/femme-antigravity-pet.git
   cd femme-antigravity-pet
   ```
2. Compile `app\FemmePet.exe`, register the `FemmePetLauncher` task, sync the Antigravity plugin folder, and launch Femme:
   ```powershell
   .\build.ps1 -Launch
   ```
3. Reload Antigravity (`Ctrl+Shift+P`, then `Developer: Reload Window`) if a chat session is already open so the `femme-pet-sync` hooks load.

## Controls

* **Toggle visibility.** Press `Win + Alt + F`.
* **Move or edge-peek.** Drag Femme with the left mouse button.
* **Settings menu.** Right-click Femme or her tray icon to trigger `Pat Femme`, switch `Animation Style` (`Style: GIF-First Mixed`, `Style: Official & Game`, `Style: Chibi & Cute`, `Style: Animated GIFs Only`, `Style: Illustrations & Cutouts`), advance with `Next Animation`, adjust `Scale` (`0.6x` to `2.0x`), toggle `Auto Walk`, `Always on Top`, or `Hide on Fullscreen`, change `Bubble Mode`, run `Reset Position`, `Hide (Win+Alt+F)`, or `Quit`.
* **Re-fetch animations (optional).** Run `.\build.ps1 -FetchAnimations -Launch` (requires `ffmpeg` in `PATH`) to re-download and regenerate `assets\animations\`.
* **Custom sprite import (optional).** Run `.\build.ps1 -CustomSpritePath path\to\sprite.png -Launch` to cut out a solid background from a custom image into `assets\femme-sprite.png`.

## How it works

```text
Antigravity IDE ──hooks.json──▶ node ./scripts/hook-bridge.mjs ──▶ POST 127.0.0.1:47841/state
                                                                          │
                                                    FemmePet.exe (WPF overlay & animation loop)
```

* `FemmePet.exe` is compiled locally from `app\FemmePet.cs` and stores user preferences in `%LOCALAPPDATA%\FemmePet\config.json` plus its ephemeral local IPC token in `%USERPROFILE%\.femme-pet\http-bridge.json`.
* `build.ps1` mirrors the plugin into `%USERPROFILE%\.gemini\config\plugins\femme-pet` as a real directory so Antigravity's Language Server discovers the `femme-pet-sync` hooks reliably even when Windows directory watchers block `agy plugin install` renames.

## Uninstall

1. Right-click Femme and click `Quit`.
2. Unregister the on-demand scheduled task and remove plugin and config files:
   ```powershell
   Unregister-ScheduledTask -TaskName FemmePetLauncher -Confirm:$false
   Remove-Item "$env:USERPROFILE\.gemini\config\plugins\femme-pet" -Recurse -Force -ErrorAction SilentlyContinue
   Remove-Item "$env:USERPROFILE\.femme-pet" -Recurse -Force -ErrorAction SilentlyContinue
   Remove-Item "$env:LOCALAPPDATA\FemmePet" -Recurse -Force -ErrorAction SilentlyContinue
   ```
3. Delete your cloned `femme-antigravity-pet` folder.

## Credits and licensing

* **Base architecture and hook pattern.** Derived from MIT-licensed Antigravity Pet patterns ([LICENSE](LICENSE)).
* **Official *Drunken Goddess Reflux* artwork (Alliance Arts Inc. / WHO YOU / character designer `odyk`).**
  * Base standing render (`assets/femme-sprite.png` and `official_render_stand.png`) sourced via [Villains Wiki](https://villains.fandom.com/wiki/Femme_Soule).
  * Official character sheet crops (`official_sheet_front.png`, `official_sheet_side.png`, `official_sheet_cloaked.png`, and `official_expr_*`) designed by `odyk` ([Alliance Arts announcement](https://alliance-arts.co.jp/en/news-detail/2794/), [Safebooru #7370494](https://safebooru.org/index.php?page=post&s=view&id=7370494)).
  * Official promo art and animations by `odyk` and `@pukeygoddess`: [Floating shots](https://x.com/odyknms/status/2048057476634067455) (`official_promo_glasses.png`), [Running chibi](https://x.com/odyknms/status/2072205269292212710) (`official_chibi_run.png`), [Lean animation](https://x.com/odyknms/status/2105238300135243865) (`anim_odyk_official_lean.gif`), [Smug sip loop](https://x.com/pukeygoddess/status/2108536585759449191) (`anim_odyk_smug_sip.gif`), [Pop-up shot loop](https://x.com/pukeygoddess/status/2127738411750764946) (`anim_pukeygoddess_popup.gif`), [200k Wishlists](https://x.com/pukeygoddess/status/2052312482480263591) (`official_wishlist_200k.png`), and [1M Wishlists](https://x.com/pukeygoddess/status/2128829175268089949) (`official_wishlist_1m.png`).
* **7TV community animated GIFs (22 emotes).**
  * `onechelo`: [FemmeDance1](https://7tv.app/emotes/01M9D2HT5SE83KAT8EB1JV0GCN), [FemmeDance](https://7tv.app/emotes/01M9D1TTTBWEWX9TNS3N1BEX9E), [Femmejumpit](https://7tv.app/emotes/01M9D2PMA7CH1R2YCFW1BJYD6V), [FemmeJam](https://7tv.app/emotes/01M9GHX0E8J2TN31PYBG46RHWQ)
  * `tiejuhmoonicantreadmyname`: [FemmeVibe](https://7tv.app/emotes/01M9E9DQMR4FMRR2QSABPVBR3Q), [FemmeVibe2](https://7tv.app/emotes/01M9E9EY8G2M6WP3DY2MJG6HXS), [FemmeVibe3](https://7tv.app/emotes/01M9E9GSH26J4ZMZZTDDHNNC3B), [FemmeVibe4](https://7tv.app/emotes/01M9EAS05BX39C3MBYBXYTCVFA), [FemmeCheers](https://7tv.app/emotes/01M9E9W8254DH85TWG9MX86RV1), [FemmeCheers2](https://7tv.app/emotes/01M9E9XG02B8RK981B3KBVYA1R), [FemmePuke](https://7tv.app/emotes/01M9E9YJ1M2SZ9TDYSR5TQWHC7)
  * `sogaard`: [DECEPTION](https://7tv.app/emotes/01M9D5EAMSNZ7Y9010616J635Z), [Femme](https://7tv.app/emotes/01M9D2M6ECW8Q605MHN9W7B874), [FEMME](https://7tv.app/emotes/01M9D33WDDNQXY214QVC9AQPM0)
  * `frost993_`: [femmehop](https://7tv.app/emotes/01M9F739SV6XP2YZ09XXKFBSZ4), [femme](https://7tv.app/emotes/01M9CR2XXJS9JETNAD34WV1F8Q)
  * `danteblaire`: [femme2](https://7tv.app/emotes/01M9EDFAZ4E1VMFY85V5A9MNY0), [femmesoule](https://7tv.app/emotes/01M9EE3PXHCEX8PMHXQTHEJ69P)
  * `dasarukun`: [femmeDance](https://7tv.app/emotes/01M9EE0QZ1CDV0NEGTSS17QTTM)
  * `vafarien`: [femmeJAM](https://7tv.app/emotes/01M9CMFWZJY23DWEV17XYPETWF)
  * `zurvivor_`: [femmeBounce](https://7tv.app/emotes/01M9GMF76J0CCW8RKA7MQM3V0C)
  * `harsew`: [pukey_vibe](https://7tv.app/emotes/01KWM2WJRH39VCYZVA6RJVB5B9)
* **Community animated loops (15 converted MP4 and Ugoira loops).**
  * [`memi`](https://x.com/melodymizuki/status/2130903571558486349) (`anim_memi_bike.gif`), [`yatsuka_mirin`](https://x.com/iknow_mirin/status/2130273772108456420) (`anim_yatsuka_rainbow_puke.gif`), [`014115r`](https://www.pixiv.net/artworks/152555610) (`anim_014115r_fullbody_dance.gif`), [`fu_nie`](https://www.pixiv.net/artworks/150817443) (`anim_fu_nie_chibi_wiggle.gif`), [`o_imotarou`](https://www.pixiv.net/artworks/144639545) (`anim_oimotarou_mouthwash.gif`), [`panatisia`](https://x.com/panatisia/status/2116026495907106933) (`anim_panatisia_chibi_bounce.gif`), [`menrome`](https://x.com/gomenrome/status/2105781345058537624) (`anim_menrome_unhinged.gif`), [`fhantzii`](https://x.com/fhantzii/status/2050287463118090499) (`anim_fhantzii_sparkle_sip.gif`), [`junho`](https://x.com/sigmman/status/2124132907891724525) (`anim_junho_groove.gif`), [`panda=hiro`](https://www.pixiv.net/artworks/153120456) (`anim_pandahiro_blush_pinup.gif`), [`taigaai4649`](https://x.com/taigaai4649/status/2126602004159938792) (`anim_taiga_floating_shots.gif`), [`twistedgrim`](https://x.com/TheTwistedGrim/status/2052440826354221566) (`anim_twistedgrim_smirk.gif`), [`walk43049101art`](https://x.com/Walk43049101Art/status/2055248684380803515) (`anim_walk430_blush_shot.gif`), [`denkyoku`](https://x.com/dddenkyoku/status/2130402181128007961) (`anim_denkyoku_showdown.gif`), [`lir_(cuhc3357)`](https://x.com/silvermeanww/status/2130953702890680656) (`anim_lir_scoreboard.gif`).
* **Community chibi and fanart cutouts (27 transparent PNGs).**
  * [`@Fgd_428`](https://x.com/Fgd_428/status/2105219347639906539) (`chibi_fgd_cheer.png`), [`@Ni7NiA7`](https://x.com/Ni7NiA7/status/2131051893866786871) (`chibi_ninia_wave.png`), [`@shitace1`](https://x.com/shitace1/status/2130623907753611571) (`chibi_shitace_darling.png`), [`@SEIKO_JL`](https://x.com/SEIKO_JL/status/2131581917267112053) (`chibi_seiko_leap.png`), [`@SORUsugar0141`](https://x.com/SORUsugar0141/status/2131660330279317672) (`chibi_soru_curious.png`), [`zhuti483486`](https://www.bilibili.com/opus/1280861386341089288) (`fanart_zhuti_pointing.png`), [`@minji525702`](https://x.com/minji525702/status/2131238928678351241) (`fanart_minji_fullbody.png`), [`@rk1z11`](https://x.com/rk1z11/status/2131326375034597455) (`fanart_rk1z11_pour.png`), [Rednote #6b1a3c98](https://www.rednote.com/discovery/item/6b1a3c98000000000a03ff0d) (`fanart_rednote_spill.png`), [`@Ekrixart`](https://x.com/Ekrixart/status/2130820701347254529) (`fanart_ekrix_rest.png`), [`osonon`](https://www.pixiv.net/artworks/153061195) (`fanart_osonon_wink.png`), [`@kokobottler`](https://x.com/kokobottler/status/2130721280559370350) (`fanart_koko_floating.png`), [`@isotwen`](https://x.com/isotwen/status/2130965904800501948) (`fanart_isotwen_heart.png`), [`vermin.`](https://www.pixiv.net/artworks/153076070) (`cut_vermin_jacket.png`), [`fenmaokongkong`](https://x.com/fenmaokongkong/status/2131097457685877081) (`cut_fenmao_lean.png`, `cut_fenmao_chibi_mini.png`, `cut_fenmao_tall_pour.png`), [`matsuda`](https://x.com/MAZDAv4xs/status/2131195146830291310) (`cut_matsuda_sit.png`), [`rina_megakuma`](https://x.com/megakumarina/status/2131227614677528867) (`cut_rina_ecstatic_glow.png`), [`taiyang_yu`](https://www.pixiv.net/artworks/153103708) (`cut_taiyang_pinup.png`), [`seion`](https://x.com/seion_alter/status/2131351568893292920) (`cut_seion_stare.png`), [`taiyaki12`](https://x.com/taiyaki12_02/status/2131358727249002787) (`cut_taiyaki_kneel.png`), [`masoq`](https://x.com/masoq095/status/2131501817867485623) (`cut_masoq_contract.png`), [`m4k3inu`](https://x.com/M4K3INU/status/2131350878829613412) (`cut_m4k3inu_sit.png`), [`wanikoro_(vchrb)`](https://safebooru.org/index.php?page=post&s=view&id=7404582) (`cut_wanikoro_yandere.png`), [`shifusart`](https://safebooru.org/index.php?page=post&s=view&id=7404069) (`cut_shifusart_manic.png`), and [Safebooru #7400413](https://safebooru.org/index.php?page=post&s=view&id=7400413) (`cut_spilled_bottle.png`).
* **Rights.** Femme Soule and *Drunken Goddess Reflux* (*Pukey Goddess Shot Trick*) are copyright Alliance Arts Inc. and WHO YOU, designed by `odyk`. All community emotes, animations, and fanart belong to their respective creators and are bundled here strictly for personal non-commercial use.
