# The pathp icon

The pathp icon is a pair of nested rounded frames, one inside another. It is meant to say what the app does: copy from one place, place in another. Path, paste.

The pair came out of a procedural design study mixing Bauhaus geometry with risograph print texture and old hardware, like TV and radio front panels. This page shows the final icons, the colors, how the dark and light switching works, and where every exploration round is archived. Nothing was thrown away.

## The final pair

| Mode | Design | 1024px PNG | Bundled in the app |
|---|---|---|---|
| Dark, the default | `04 Slate Minimal` | [icon_dark_slate_minimal_1024.png](../assets/icons/final/icon_dark_slate_minimal_1024.png) | `Resources/AppIcon.icns`, `Resources/AppIconDark.icns` |
| Light | `08 03 slate screen` | [icon_light_slate_screen_1024.png](../assets/icons/final/icon_light_slate_screen_1024.png) | `Resources/AppIconLight.icns` |

<p>
  <img src="../assets/icons/final/icon_dark_slate_minimal_1024.png" width="160" alt="pathp dark icon (04 Slate Minimal)" />
  <img src="../assets/icons/final/icon_light_slate_screen_1024.png" width="160" alt="pathp light icon (08 03 slate screen)" />
</p>

The design numbers, like `04` and `08 03`, are the names the designs had during the exploration rounds below. They are kept as-is so the archive stays traceable.

## Colors and texture

Every icon in the final family uses the same five matte colors, with a light film grain over the surface (`strength=5.4`) so it feels printed rather than flat.

| Color | Hex | Where it shows up |
|---|---|---|
| Slate | `#3D5462` | The dark icon's outer frame, the light icon's middle screen. |
| Cream | `#F2E8D6` | The light icon's outer frame, the dark icon's nested frame and pill indicator. |
| Espresso | `#2E2019` | The light icon's recessed frame and pill indicator. |
| Deep Ink | `#24211F` | The dark icon's middle frame and dark status dot. |
| Apricot | `#DA7248` | The inner focal block and the accent status dot. That small orange square is the thing your eye lands on. |

## Dark and light switching

The app bundles both icons, plus a compiled full-bleed Light, Dark and Tintable asset catalog (`Resources/Assets.car`), in `Contents/Resources/`. The full-bleed catalog is what stops black bars appearing beside the icon in Finder's expanded Applications preview under force dark icons.

By default the icon is on Auto and follows the macOS appearance. `Sources/App/Modules/Config/ConfigModule.swift` watches for appearance changes and updates both the application icon and the Dock tile, so macOS Dock dark-icon mode preserves the exact slate `#3D5462` instead of crushing it to near-black.

You can override it in the Config window, opened from the menu bar just above Quit all. The App icon control offers Auto, Dark and Light, next to Start on login, and your choice is saved in `UserDefaults` as `appIconMode`.

When pathp is not running, Finder shows the bundled dark icon. That is one of the known limits in [limitations.md](limitations.md).

## The exploration archive

All generated icons, comparison sheets, `.icns` builds and generator scripts are preserved under `assets/icons/`, round by round:

| Round | Folder | What is in it | Contact sheet |
|---|---|---|---|
| Early AI risograph studies | [assets/icons/risograph_ai/](../assets/icons/risograph_ai/) | The first AI-generated Bauhaus and risograph JPG explorations. | Individual JPGs |
| Procedural risograph trio | [assets/icons/risograph_trio/](../assets/icons/risograph_trio/) | The first Python-generated trio: `riso_1_orbit`, `riso_2_overprint`, `riso_3_framed`, with previews. | [riso_1_orbit_preview.png](../assets/icons/risograph_trio/riso_1_orbit_preview.png) |
| Round 1: 20-icon geometric grid | [assets/icons/gallery20/](../assets/icons/gallery20/) | 20 Bauhaus and Braun-inspired geometric icons, `icon_01.png` to `icon_20.png`. | [gallery_20.png](../assets/icons/gallery20/gallery_20.png) |
| Round 2: 8 refined hardware icons | [assets/icons/round3_8/](../assets/icons/round3_8/) | 8 refined TV and radio chassis compositions, `r3_01.png` to `r3_08.png`. | [round3_8.png](../assets/icons/round3_8/round3_8.png) |
| Round 3: 12 remix variations | [assets/icons/remix_12/](../assets/icons/remix_12/) | 12 color and geometry remixes, `remix_01.png` to `remix_12.png`. | [remix_12.png](../assets/icons/remix_12/remix_12.png) |
| Round 4: 12 pure 04 + 03 combos | [assets/icons/pure_combos_12/](../assets/icons/pure_combos_12/) | 12 strict combinations of designs `04` and `03`. This round produced `04 Slate Minimal`, the dark icon. | [pure_combos_12.png](../assets/icons/pure_combos_12/pure_combos_12.png) |
| Round 5: 16 position variations | [assets/icons/positions_16/](../assets/icons/positions_16/) | 2 originals plus 14 inner-frame position and palette shifts. This round produced `08 03 slate screen`, the light icon. | [positions_16.png](../assets/icons/positions_16/positions_16.png) |
| Round 6: 3D hardware lighting | [assets/icons/dark_3d/](../assets/icons/dark_3d/) | Subtle, sculpted and deep lighting tests on design `04`, as PNGs and `.icns` files. | [dark_04_3d_compare.png](../assets/icons/dark_3d/dark_04_3d_compare.png) |
| Round 7: stepped-well depth | [assets/icons/dark_3d_deepwell/](../assets/icons/dark_3d_deepwell/) | Deeper stepped-well lighting tests on design `04`. | [dark_04_deepwell_compare.png](../assets/icons/dark_3d_deepwell/dark_04_deepwell_compare.png) |
| Final deliverables | [assets/icons/final/](../assets/icons/final/) | The selected dark and light 1024px PNGs and `.icns` files, the full-bleed `AppIcon.icon` source bundle, a cream pocket alternate, and a preview. | [dark_and_light_preview.png](../assets/icons/final/dark_and_light_preview.png) |
| Native menu bar glyph | [assets/icons/menubar/](../assets/icons/menubar/) | The simplified Bauhaus nested-square template icon for the menu bar, 18x18 at 1x, 36x36 at 2x, with a 512x512 source and a preview. | [menubar_preview.png](../assets/icons/menubar/menubar_preview.png) |

## Contact sheets

A few rounds are worth seeing at a glance. The rest are in the folders above.

### Round 4: pure combinations

![Pure combinations contact sheet](../assets/icons/pure_combos_12/pure_combos_12.png)

### Round 5: position variations

![Position variations contact sheet](../assets/icons/positions_16/positions_16.png)

### Rounds 6 and 7: 3D lighting

![3D hardware lighting comparison](../assets/icons/dark_3d/dark_04_3d_compare.png)

![Deep stepped-well comparison](../assets/icons/dark_3d_deepwell/dark_04_deepwell_compare.png)

## Generator scripts

The procedural icons were generated with Python scripts in [assets/icons/scripts/](../assets/icons/scripts/). They need Python 3 with `Pillow` and `numpy`.

| Script | Writes to |
|---|---|
| `make_riso_icons.py` | `assets/icons/risograph_trio/` |
| `make_20_icons.py` | `assets/icons/gallery20/` |
| `make_round3_8.py` | `assets/icons/round3_8/` |
| `make_remix_12.py` | `assets/icons/remix_12/` |
| `make_pure_combos_12.py` | `assets/icons/pure_combos_12/` |
| `make_positions_16.py` | `assets/icons/positions_16/` |
| `make_3d_dark.py` | `assets/icons/dark_3d/` |
| `make_3d_deepwell.py` | `assets/icons/dark_3d_deepwell/` |
| `make_app_icon_bundle.py` | `assets/icons/final/AppIcon.icon/` and `Resources/Assets.car` |
| `make_menubar_icon.py` | `assets/icons/menubar/` and `Resources/MenuBarIcon*.png` |
