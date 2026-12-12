# Femme Antigravity Pet

An offline-first Windows desktop companion for Google Antigravity featuring Femme Soule from *Drunken Goddess Reflux* (*Pukey Goddess Shot Trick*). She sits on your desktop without stealing window focus, reads Antigravity agent lifecycle hooks over localhost loopback, and switches between 42 official renders, game expression sprites, 7TV animated GIFs, chibi sprites, and fanart cutouts based on what the agent is doing.

![Femme Antigravity Pet Showcase](docs/images/showcase.png)

## Features

* **Live context and emotion bubbles.** `scripts/hook-bridge.mjs` inspects Antigravity `SessionStart`, `PreInvocation`, `PreToolUse`, `PostToolUse`, and `Stop` events to react to file inspection, planning, coding, build runs, tests, errors, background agents, and prompts.
* **42 bundled clips.** Combines 11 official *Drunken Goddess Reflux* renders and sheet crops, 17 transparent 7TV animated game GIFs, 5 chibi cutouts, and 9 illustrated fanart cutouts across five style modes (`Mixed (All)`, `Official & Game`, `Chibi & Cute`, `Animated 7TV GIFs`, and `Fanart`).
* **Smooth high-DPI illustration rendering.** Renders high-resolution official art, fanart cutouts, and `4x.gif` emotes using `BitmapScalingMode.HighQuality`, with optional per-clip `renderMode` selection.
* **Respects Quit and Task Manager.** Clicking `Quit` in the right-click menu or ending `FemmePet.exe` in Task Manager prevents hooks from relaunching the pet until you launch `FemmePet.exe` or run `.\build.ps1 -Launch` again.
* **Offline at runtime.** `FemmePet.exe` binds only to `127.0.0.1:47841` with a per-launch 32-character token stored in `%USERPROFILE%\.femme-pet\http-bridge.json`. It makes zero outbound network requests and installs zero global keyboard or mouse hooks (`WH_KEYBOARD_LL` is omitted).
* **Window controls.** Uses `WS_EX_TOOLWINDOW` to stay out of `Alt+Tab`, supports `Win + Alt + F` visibility toggling, includes a synchronized system tray icon, auto-walks along the bottom work area, snaps to screen edges, and hides during true D3D fullscreen apps without false-triggering on Windows Focus Assist (`QUNS_BUSY`).

## Requirements

* Windows 10 or Windows 11 with built-in `.NET Framework 4.x` (`csc.exe`).
* Node.js 18 or newer (`node` in `PATH`) for `scripts/hook-bridge.mjs`.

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
* **Settings menu.** Right-click Femme or her tray icon to trigger `Pat Femme`, switch `Animation Style` (`Mixed (All)`, `Official & Game`, `Chibi & Cute`, `Animated 7TV GIFs`, `Fanart`), advance with `Next Animation`, adjust `Scale` (`0.6x` to `2.0x`), toggle `Auto Walk`, `Always on Top`, or `Hide on Fullscreen`, change `Bubble Mode`, run `Reset Position`, `Hide (Win+Alt+F)`, or `Quit`.
* **Re-fetch animations (optional).** Run `.\build.ps1 -FetchAnimations -Launch` to re-download and regenerate `assets\animations\`.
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
  * Official promotional illustration (`official_promo_glasses.png`) by `odyk` ([Original post](https://x.com/odyknms/status/2048057476634067455), [Safebooru #6700772](https://safebooru.org/index.php?page=post&s=view&id=6700772)) and running chibi (`official_chibi_run.png`) by `odyk` ([Original post](https://x.com/odyknms/status/2072205269292212710), [Safebooru #7401486](https://safebooru.org/index.php?page=post&s=view&id=7401486)).
  * Official milestone illustrations (`official_wishlist_200k.png`, [200k Wishlists post](https://x.com/pukeygoddess/status/2052312482480263591), [Safebooru #6736390](https://safebooru.org/index.php?page=post&s=view&id=6736390); `official_wishlist_1m.png`, [1M Wishlists post](https://x.com/pukeygoddess/status/2128829175268089949), [Safebooru #7378053](https://safebooru.org/index.php?page=post&s=view&id=7378053)).
* **7TV community animated GIFs (17 emotes).**
  * Uploaded by `onechelo`: [FemmeDance1](https://7tv.app/emotes/01M9D2HT5SE83KAT8EB1JV0GCN) (`7tv_femme_dance1.gif`), [FemmeDance](https://7tv.app/emotes/01M9D1TTTBWEWX9TNS3N1BEX9E) (`7tv_femme_dance.gif`), [Femmejumpit](https://7tv.app/emotes/01M9D2PMA7CH1R2YCFW1BJYD6V) (`7tv_femme_smug_sway.gif`), [FemmeJam](https://7tv.app/emotes/01M9GHX0E8J2TN31PYBG46RHWQ) (`7tv_femme_jam_head.gif`)
  * Uploaded by `dasarukun`: [femmeDance](https://7tv.app/emotes/01M9EE0QZ1CDV0NEGTSS17QTTM) (`7tv_femme_wide_dance.gif`)
  * Uploaded by `vafarien`: [femmeJAM](https://7tv.app/emotes/01M9CMFWZJY23DWEV17XYPETWF) (`7tv_femme_jam.gif`)
  * Uploaded by `tiejuhmoonicantreadmyname`: [FemmeVibe](https://7tv.app/emotes/01M9E9DQMR4FMRR2QSABPVBR3Q) (`7tv_femme_vibe_guns.gif`), [FemmeVibe2](https://7tv.app/emotes/01M9E9EY8G2M6WP3DY2MJG6HXS) (`7tv_femme_vibe_calm.gif`), [FemmeVibe3](https://7tv.app/emotes/01M9E9GSH26J4ZMZZTDDHNNC3B) (`7tv_femme_shocked.gif`), [FemmeVibe4](https://7tv.app/emotes/01M9EAS05BX39C3MBYBXYTCVFA) (`7tv_femme_vibe_fast.gif`), [FemmeCheers](https://7tv.app/emotes/01M9E9W8254DH85TWG9MX86RV1) (`7tv_femme_cheers.gif`), [FemmeCheers2](https://7tv.app/emotes/01M9E9XG02B8RK981B3KBVYA1R) (`7tv_femme_cheers_close.gif`), [FemmePuke](https://7tv.app/emotes/01M9E9YJ1M2SZ9TDYSR5TQWHC7) (`7tv_femme_puke.gif`)
  * Uploaded by `sogaard`: [DECEPTION](https://7tv.app/emotes/01M9D5EAMSNZ7Y9010616J635Z) (`7tv_femme_deception.gif`), [Femme](https://7tv.app/emotes/01M9D2M6ECW8Q605MHN9W7B874) (`7tv_femme_sing.gif`), [FEMME](https://7tv.app/emotes/01M9D33WDDNQXY214QVC9AQPM0) (`7tv_femme_scheme_point.gif`)
  * Uploaded by `zurvivor_`: [femmeBounce](https://7tv.app/emotes/01M9GMF76J0CCW8RKA7MQM3V0C) (`7tv_femme_bounce.gif`)
* **Community chibi and fanart cutouts (Safebooru & original creators).**
  * [`@Fgd_428`](https://x.com/Fgd_428/status/2105219347639906539) (`chibi_fgd_cheer.png`, [Safebooru #7335851](https://safebooru.org/index.php?page=post&s=view&id=7335851))
  * [`@Ni7NiA7`](https://x.com/Ni7NiA7/status/2131051893866786871) (`chibi_ninia_wave.png`, [Safebooru #7401869](https://safebooru.org/index.php?page=post&s=view&id=7401869))
  * [`@shitace1`](https://x.com/shitace1/status/2130623907753611571) (`chibi_shitace_darling.png`, [Safebooru #7396052](https://safebooru.org/index.php?page=post&s=view&id=7396052))
  * [`@SEIKO_JL`](https://x.com/SEIKO_JL/status/2131581917267112053) (`chibi_seiko_leap.png`, [Safebooru #7404955](https://safebooru.org/index.php?page=post&s=view&id=7404955))
  * [`@SORUsugar0141`](https://x.com/SORUsugar0141/status/2131660330279317672) (`chibi_soru_curious.png`, [Safebooru #7405600](https://safebooru.org/index.php?page=post&s=view&id=7405600))
  * [`zhuti483486`](https://www.bilibili.com/opus/1280861386341089288) (`fanart_zhuti_pointing.png`, [Safebooru #7405592](https://safebooru.org/index.php?page=post&s=view&id=7405592))
  * [`@minji525702`](https://x.com/minji525702/status/2131238928678351241) (`fanart_minji_fullbody.png`, [Safebooru #7402982](https://safebooru.org/index.php?page=post&s=view&id=7402982))
  * [`@rk1z11`](https://x.com/rk1z11/status/2131326375034597455) (`fanart_rk1z11_pour.png`, [Safebooru #7402963](https://safebooru.org/index.php?page=post&s=view&id=7402963))
  * [Rednote post](https://www.rednote.com/discovery/item/6b1a3c98000000000a03ff0d) (`fanart_rednote_spill.png`, [Safebooru #7401310](https://safebooru.org/index.php?page=post&s=view&id=7401310))
  * [`@Ekrixart`](https://x.com/Ekrixart/status/2130820701347254529) (`fanart_ekrix_rest.png`, [Safebooru #7401264](https://safebooru.org/index.php?page=post&s=view&id=7401264))
  * [`osonon`](https://www.pixiv.net/artworks/153061195) (`fanart_osonon_wink.png`, [Safebooru #7398714](https://safebooru.org/index.php?page=post&s=view&id=7398714))
  * [`@kokobottler`](https://x.com/kokobottler/status/2130721280559370350) (`fanart_koko_floating.png`, [Safebooru #7396997](https://safebooru.org/index.php?page=post&s=view&id=7396997))
  * [`@isotwen`](https://x.com/isotwen/status/2130965904800501948) (`fanart_isotwen_heart.png`, [Safebooru #7399571](https://safebooru.org/index.php?page=post&s=view&id=7399571))
* **Rights.** Femme Soule and *Drunken Goddess Reflux* (*Pukey Goddess Shot Trick*) are copyright Alliance Arts Inc. and WHO YOU, designed by `odyk`. All community emotes and fanart belong to their respective creators and are bundled here strictly for personal non-commercial use.
