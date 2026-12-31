# TriggerBar

A World of Warcraft addon for playing with a gamepad.

## What it does

- **Cross bar:** the gamepad action bar is fully visible while you hold a trigger or shoulder button, or while you have a target. Otherwise it goes back to the game's normal fade.
- **Reticle dot:** the gamepad reticle stays hidden and fades in while you hold **both** triggers.
- **Name display:** while the dot is visible, the name of the unit or object under it is shown above the dot:
  - units are colored by class (players) or reaction (NPCs), with Elite, Rare, Boss, Dead and AFK tags
  - items and world objects (loot, chests, nodes) are shown in gold
  - incomplete quest objectives (for example `3/8 Boars slain`) are listed under the name
- **Names at the mouse cursor:** while the mouse cursor is visible, the same name display follows the cursor. You don't have to hold any buttons. You can turn this off in `/trigbar`.
- **Hidden elements:** some parts of the controller UI are see-through unless you hold a button. By default the left and right shoulder icons and their backgrounds (`LeftShoulderIcon`, `LeftShoulderBackground`, `RightShoulderIcon`, `RightShoulderBackground` on `GamepadMainActionBarFramePageUnit`) only show while you hold LB or RB. The shadow behind the controller layout (every element whose name starts with `Gamepad` and ends with `BackgroundFocus`) is always hidden.
- Values the game marks as secret in combat are skipped, so the addon doesn't throw errors.

## Install

Copy the `TriggerBar` folder into your game's `Interface/AddOns/` folder.

`QuietUI` is listed as an optional dependency. If it's installed, it loads before TriggerBar.

## Settings

Type `/trigbar` to open the settings window, or find **TriggerBar** under **Options → AddOns**. Every feature can be turned on or off there, and the changes apply right away. Settings are saved per account.

| Option | Default | Meaning |
|---|---|---|
| Show cross bar on trigger | on | Action bar fully visible while a trigger or shoulder is held, or you have a target |
| Hide reticle dot | on | Reticle hidden until both triggers are held |
| Show name above the dot | on | Name display while both triggers are held |
| Also at the mouse cursor | on | Name display at the cursor while it is visible, no buttons needed |
| Items and objects | on | Names of loot, chests and nodes |
| Quest objectives | on | Incomplete quest objectives |
| Race / creature type | off | Race or creature type in the info line |
| Level | off | Level in the info line |
| Guild | off | The `<guild>` line |
| Hide shoulder icons | on | LB / RB icons only show while LB or RB is held |
| Hide controller shadow | on | Shadow behind the controller layout always hidden |
| Hide macro names | on | Macro names on the action buttons always hidden |

Font sizes, fade speed and text offset are still values at the top of `TriggerBar.lua`:

| Setting | Default | Meaning |
|---|---|---|
| `DOT_FADE_SPEED` | `8` | Reticle fade speed (100 = instant) |
| `NAME_SIZE` / `INFO_SIZE` | `14` / `11` | Font sizes |
| `NAME_OFFSET_Y` | `10` | Space between the dot and the text |

## Hiding more elements

Find the element's name with `/fstack` in the game. Then add a line to the `HIDDEN` list in `TriggerBar.lua`:

```lua
local HIDDEN = {
  { path = "GamepadMainActionBarFramePageUnit.LeftShoulderIcon", show = Shoulders },
  { path = "SomeFrame.SomePart", show = Shoulders },
}
```

To hide every element whose name fits a pattern, use `match` instead of `path`:

```lua
  { match = "^Gamepad.*BackgroundFocus$", show = Never },
```

`^` means the name starts there, `$` means it ends there, and `.*` means anything in between.

`show` decides when the element is visible. `Shoulders` means while LB or RB is held; `BothTriggers` means while both triggers are held, and `Never` means always hidden.

## Finding an element's name

Some elements, like textures, don't show up in `/fstack`. These commands help:

- `/trigbar list` prints every texture in the controller UI: its name, its image name, and whether it is shown. Add a word to search, for example `/trigbar list shadow`.
- `/trigbar try Name.Part` hides one element so you can see if it's the right one. Type the same command again to bring it back. Example: `/trigbar try GamepadMainActionBarFrame.#2`.

A name like `.#2` means the 2nd unnamed texture of that frame. You can use it in the `HIDDEN` list the same way.

## Debug commands

Type `/trigbar hidden`, then hold LB or RB for 4 seconds. The addon prints whether each hidden element was found, whether it is shown, and its alpha.

Type `/trigbar debug`, then hold both triggers over a unit or item for 4 seconds. The addon prints what it detects to chat.

## Install with WoWDeck (Steam Deck)

In WoWDeck, go to **Get Addons → Manual Install** and paste:

```
MariusNilsenCA/TriggerBar
```

WoWDeck installs the latest release and finds updates by itself.

## Making a release

1. On GitHub, open **Releases → Draft a new release**.
2. Type a new tag such as `v1.0.1` and click **Create new tag**, then **Publish release**.
3. About a minute later, GitHub Actions attaches `TriggerBar-v1.0.1-forever.zip` and a `release.json` to the release. WoWDeck needs these two files.
