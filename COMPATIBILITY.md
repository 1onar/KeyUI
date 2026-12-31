# KeyUI - WoW Version Compatibility Guide

## Overview

KeyUI uses an **All-in-One approach** with runtime version detection to support all active WoW versions from a single codebase:

- **Retail** (12.1.7 and 12.1.5 Midnight) - Build 120107 / 120105
- **Forever** (1.60.1) - Build 16001
- **MoP Classic** (5.5.4) - Build 50504
- **Anniversary Edition** (2.5.6) - Build 20506
- **Classic Era** (1.15.9) - Build 11509

**Forever is not a Classic client.** Its content is classic Azeroth, but it runs the Mainline
client: the Retail 12.1 API with secret values, the Mainline templates and the Mainline atlases.
Its build number only looks like Classic. Code that follows the *client* therefore checks
`addon.VERSION.isModern` (Retail or Forever), not `isRetail`. The Forever UI adds a handful of
`Camelot` overrides (`Blizzard_ActionBar/Camelot/`) that change looks, not action slots.

### Local API Snapshots Used for Compatibility Validation

`API/` (gitignored) holds one Blizzard UI source snapshot per client, used as source-of-truth
during compatibility audits. Last refreshed 2026-12-26:

| Folder | Client | Build | `_resources` build |
|---|---|---|---|
| `API/retail` | Retail | 12.1.7.71586 | 12.1.7 (71263) |
| `API/forever` | Forever | 1.60.1.71619 | 1.60.1 (71139) |
| `API/mists` | MoP Classic | 5.5.4.71317 | 5.5.4 (69155) |
| `API/anniversary` | Anniversary | 2.5.6.71321 | 2.5.6 (68575) |
| `API/classic_era` | Classic Era | 1.15.9.71313 | 1.15.9 (69109) |

Each folder holds:

- the contents of `Interface/AddOns` from the matching [Gethe/wow-ui-source](https://github.com/Gethe/wow-ui-source)
  branch (`live`, `forever`, `classic`, `classic_anniversary`, `classic_era`). `update-api.sh`
  strips that prefix, so the `Blizzard_*` folders sit directly in `API/<client>/` (e.g.
  `API/retail/Blizzard_Menu/MenuUtil.lua`); searches under `API/<client>/Interface/AddOns`
  find nothing
- `version.txt` with that build
- `_resources/` with `AtlasInfo.lua`, `GlobalAPI.lua`, `Templates.lua`, `Events.lua`,
  `FrameXML.lua`, `Frames.lua`, `Mixins.lua`, `LuaEnum.lua` and `GlobalStrings/enUS.lua` from
  [Ketho/BlizzardInterfaceResources](https://github.com/Ketho/BlizzardInterfaceResources), the
  source for atlas names and for the luacheck globals list. That repository trails the clients
  by weeks at times, so its build is recorded separately in `_resources/version.txt`.

Unlike the older client exports, wow-ui-source keeps Blizzard's flavor subfolders, e.g.
`Blizzard_ActionBar/Shared/ActionButton.lua` instead of `Blizzard_ActionBar/ActionButton.lua`.
The `classic_anniversary` branch is stored with CRLF line endings.

#### Keeping the snapshots current

```sh
tools/update-api.sh check            # upstream build vs. KeyUI.toc and API/
tools/update-api.sh update           # refresh every flavor that changed
tools/update-api.sh update forever   # refresh one flavor
tools/update-api.sh resources        # refresh only _resources/ (e.g. after adding a file)
```

`update` prints which files in `Blizzard_APIDocumentationGenerated` changed (`~`), appeared (`+`)
or disappeared (`-`) before it replaces a snapshot. Review that list for anything KeyUI calls,
then update the table above. `check` exits 1 when an upstream interface version is missing from
`## Interface` in `KeyUI.toc`, or when a client's build is newer than the one in the table
above. It reads the `Build` column of that table (the row starting with `` `API/<flavor>` ``),
so keep the rows in that shape.

The **API Watch** workflow (`.github/workflows/api-watch.yml`) runs `check` every Monday and
opens one issue per missing interface version, and one per client whose build moved on since
the audit (a build can change the API under the same interface version). To track another
client (a PTR, `classic_titan`, a Forever PTR after launch), add a line to `FLAVORS` in
`tools/update-api.sh`.

#### PTR preview (checked 2026-12-26)

The PTRs are not tracked in `FLAVORS`, and `KeyUI.toc` lists only live interface versions; API
Watch reports 120200 and 16002 once they go live. Checked against wow-ui-source `ptr2`
(12.2.0.71601, resources 71509) and `forever_ptr` (1.60.2.71567, resources 71567); a later
check only needs the diff from these builds:

- Every `C_X.Y` call in KeyUI and every name in `tools/luacheck/wow_globals.lua` exists on both
  PTRs outside `Blizzard_Deprecated*`. No function or event KeyUI uses was removed
  (`SimpleAnimVertexColorAPI` was only renamed; KeyUI does not animate vertex colors).
- 12.2 adds **secret capabilities**: a secret value carries `SecretCaps` (`Scalar`, `Format`,
  `Toggle`, `Color`, `Asset`, `Index`, see `SecretTagConstantsDocumentation.lua`), and sinks
  such as `SetAlpha`, `SetVertexColor`, `SetDesaturation`, `SetTexture`, `SetAtlas` and
  `Cooldown:SetSwipeColor` accept a secret argument only with the capability they name in
  `SecretArgumentsRequiredCaps`. Whether a value is secret is still decided by `SecretWhen*`
  and `SecretReturns`. Among KeyUI's calls those are the same five as on live
  (`C_ActionBar.GetActionCharges`, `GetActionCooldown`, `GetActionDisplayCount`,
  `GetActionLossOfControlCooldownInfo`, `C_Spell.GetSpellCooldown`), and KeyUI hands their
  values only to `SetText` and `SetCooldownFromDurationObject` or tests them inside `pcall`.
  Neither is affected.
- `C_Spell.GetSpellTexture`, `IsSpellHarmful` and `IsSpellHelpful` gained `SecretCaps` with
  policy `Unconditional` but no `SecretWhen*`: called with a plain spell ID they still return
  plain values.

## Version Detection System

### VersionCompat.lua

All version detection is centralized in `VersionCompat.lua`. This module runs at addon load and provides the `addon.VERSION` table:

```lua
addon.VERSION = {
    build = 120107,              -- Raw build number
    isRetail = true,             -- Build >= 100000
    isForever = false,           -- WOW_PROJECT_ID is WOW_PROJECT_CAMELOT, or Build 16000-17000
    isModern = true,             -- isRetail or isForever: the Mainline client family
    isClassic = false,           -- not isModern
    isVanilla = false,           -- isClassic and Build 11500-16000
    isAnniversary = false,       -- isClassic and Build 20500-30000
    isMoP = false,               -- isClassic and Build 50500-60000
    USE_ATLAS = true,            -- Atlas API available (isModern)
    string = "Retail (Build 120107)"  -- Human-readable version
}
```

Forever is the game type `camelot` of the Mainline client. `Blizzard_ProjectConstants/Camelot/ProjectConstants.lua`
is loaded only for that game type (`[AllowLoadGameType camelot]` in the TOC); it defines
`WOW_PROJECT_CAMELOT = 18` and sets `WOW_PROJECT_ID` to it. On every other client, Retail
included, `WOW_PROJECT_CAMELOT` is nil, so the test has to guard against `nil == nil`. The
build window is the second way in and keeps Forever detected if the constants ever differ
from the 1.60.1 source; the project id keeps it detected once the interface number leaves
16000-17000. Neither has been checked in-game: `tools/harness/scenarios/client.lua` only
pins the rule.

### How to Use in Code

**Check for Mainline client vs Classic:**
```lua
if addon.VERSION.isModern then
    -- Mainline client (Retail, Forever): modern APIs, secret values, combat lockdown rules
else
    -- Use Classic fallback
end
```

Use `isRetail` only for things that really belong to the Retail *game* (its content and
features), not to the client. Everything else, such as templates, atlases and combat restrictions,
goes on `isModern`.

**Check for Atlas support (textures):**
```lua
local USE_ATLAS = addon.VERSION.USE_ATLAS

if USE_ATLAS then
    texture:SetAtlas("Minimal_SliderBar_Button_Left")   -- the name of an atlas entry, not a file
else
    texture:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\MinimalSliderBar")
    texture:SetTexCoord(0.03125, 0.375, 0.320312, 0.46875)
end
```

`addon:SetTexture(texture, atlasName, filePath, texCoords)` (UIHelpers.lua) is this branch as
one call.

**Check for specific version:**
```lua
if addon.VERSION.isAnniversary then
    -- Anniversary-specific code
end
```

## API Compatibility Layer

### Core.lua - API_COMPAT

The `API_COMPAT` table in `Core.lua` detects available WoW APIs. The files of `Core/` read
it as `addon.api_compat`. It has 13 flags:

| Flag | True when |
|------|-----------|
| `has_modern_spellbook` | `C_SpellBook.GetNumSpellBookSkillLines` exists (Retail, Forever) |
| `has_legacy_spell_api` | the globals `GetSpellBookItemInfo` and `GetNumSpellTabs` exist (the Classic clients) |
| `has_assisted_combat` | `C_AssistedCombat.IsAvailable` exists |
| `has_actionbar_getspell` | `C_ActionBar.GetSpell` exists |
| `has_modern_action_cooldown` | `C_ActionBar.GetActionCooldown` exists |
| `has_modern_spell_cooldown` | `C_Spell.GetSpellCooldown` exists |
| `has_modern_action_usable` | `C_ActionBar.IsUsableAction` exists |
| `has_modern_action_in_range` | `C_ActionBar.IsActionInRange` exists |
| `has_modern_display_count` | `C_ActionBar.GetActionDisplayCount` exists |
| `has_modern_action_charges` | `C_ActionBar.GetActionCharges` exists |
| `has_action_duration_objects` | `C_ActionBar.GetActionCooldownDuration` exists |
| `has_spell_duration_objects` | `C_Spell.GetSpellCooldownDuration` exists |
| `cooldowns_may_be_secret` | `C_Secrets.HasSecretRestrictions()` says so (Retail 12.x, Forever) |

The `has_modern_*` and duration-object APIs exist on all five clients, so those flags do not
tell Retail from Classic; `cooldowns_may_be_secret` does (see "Secret Values" below).

### API Differences by Version

| Feature | Retail API | Classic API | Availability Flag |
|---------|------------|-------------|-------------------|
| **Spellbook** | `C_SpellBook.GetNumSpellBookSkillLines()` | `GetNumSpellTabs()` | `API_COMPAT.has_modern_spellbook` |
| **Spell Info** | `C_SpellBook.GetSpellBookItemInfo(i, bank)` | `GetSpellBookItemInfo(i, "spell")` | `API_COMPAT.has_legacy_spell_api` |
| **Spell Pickup** | `C_SpellBook.PickupSpellBookItem(slot, bank)` | `PickupSpellBookItem(slot, "spell")` | `API_COMPAT.has_modern_spellbook` |
| **Spell Rank** | `spellBookItemInfo.subName` | `GetSpellBookItemName(slot, "spell")` (2nd return) | `API_COMPAT.has_modern_spellbook` |
| **Actionbar GetSpell** | `C_ActionBar.GetSpell(slot)` | `GetActionInfo(slot)` fallback | `API_COMPAT.has_actionbar_getspell` |
| **Assisted Combat Action** | `C_ActionBar.IsAssistedCombatAction(slot)` | Availability depends on runtime APIs | Runtime guard (`C_AssistedCombat.IsAvailable()` + `C_ActionBar` checks) |
| **PutActionInSlot** | `C_ActionBar.PutActionInSlot(slot)` | N/A | Runtime guard (`C_ActionBar.PutActionInSlot`) |
| **Addon Check** | `C_AddOns.IsAddOnLoaded(name)` | `C_AddOns.IsAddOnLoaded(name)` (the bare `IsAddOnLoaded` is gone on all five clients) | `addon.compat.is_addon_loaded(name)` |

### Feature Audit from Local API Dumps

Re-validated 2026-11-22 against the five snapshots listed above; every point below still holds.
The Forever update (70450 → 70707) made `GetActiveLossOfControlData` secret and changed
`IsSpellCrowdControl`, neither of which KeyUI calls. The 2026-11-22 updates add only APIs KeyUI
does not call: `EncodingDeserializeSizeLimit` (Retail, Forever), `C_BattleNet.IsGameAccountOnSameRealm`
and `C_Mail.IsCODEnabled` (Forever); MoP changed no file. Forever matches Retail on every point:

- `BINDINGS_LOADED` exists in **all five** dumps. `addon.compat.has_event` still reports it only
  for Anniversary, Forever and Retail, the clients it was verified on in-game.
- `C_ActionBar.GetSpell` and `C_ActionBar.IsAssistedCombatAction` exist in **all five** dumps.
- `C_ActionBar.PutActionInSlot` exists **only** in `retail` and `forever`.
- `C_AssistedCombat.IsAvailable` exists in all five dumps; actual availability is determined
  at runtime.
- `C_SpellBook.GetNumSpellBookSkillLines` exists **only** in `retail` and `forever`. Forever
  also lacks the legacy globals (`GetSpellInfo`, `GetSpellTabInfo`, `PickupSpell`, ...), so it
  takes the `has_modern_spellbook` path.
- `C_ActionBar.GetActionCooldown`, `IsUsableAction`, `IsActionInRange`,
  `GetActionDisplayCount`, `GetActionCharges` and `C_Spell.GetSpellCooldown` /
  `GetSpellCharges` exist in **all five** dumps. Feature-detecting these therefore does not
  distinguish Retail from Classic -- see the note on secret values below.
- Forever's key bindings are a superset of Retail's (extra: `GAMEPADACTIONBUTTON1-8`,
  `TOGGLECOREABILITIESBOOK`, `TOGGLELEGACYSYSTEM`, ...). Unknown bindings use the generic label.

Developer note:

- Re-run API checks from the repository root before changing compatibility guards:
  - `rg -n "BINDINGS_LOADED" API/*/Blizzard_APIDocumentationGenerated/KeyBindingsDocumentation.lua`
  - `rg -n "Name = \"(PutActionInSlot|IsAssistedCombatAction|GetSpell)\"" API/*/Blizzard_APIDocumentationGenerated/ActionBarFrameDocumentation.lua`
  - `rg -n "Name = \"IsAvailable\"" API/*/Blizzard_APIDocumentationGenerated/AssistedCombatDocumentation.lua`

### Secret Values (Retail 12.x and Forever)

Retail 12.0 introduced *secret values*: cooldown and charge timings that tainted (addon) code
may not read. Forever inherits them with the Mainline client. This is the single biggest
behavioural difference between the Mainline clients and Classic today, and it is **not**
detectable by checking whether a function exists.

**What is readable.** In `API/retail/Blizzard_APIDocumentationGenerated/SpellSharedDocumentation.lua`
(identical in `API/forever`) the fields of `SpellCooldownInfo`, `SpellChargeInfo` and `SpellLossOfControlInfo` that carry
`NeverSecret = true` stay readable under all circumstances:

| Struct | Always readable | May be secret |
|---|---|---|
| `SpellCooldownInfo` | `isEnabled`, `isActive`, `isOnGCD` | `startTime`, `duration`, `modRate` |
| `SpellChargeInfo` | `maxCharges`, `isActive` | `currentCharges`, `cooldownStartTime`, `cooldownDuration`, `chargeModRate` |
| `SpellLossOfControlInfo` | `isActive`, `shouldReplaceNormalCooldown` | `startTime`, `duration`, `modRate` |

The same file in the Classic dumps is identical except that every `NeverSecret` marker is
absent -- on those clients nothing is secret in the first place.

**Why `SetCooldown` is not a way out.** `SetCooldown`, `SetCooldownDuration` and
`SetCooldownFromDurationObject` are all annotated `SecretArguments = "AllowedWhenUntainted"`
(`FrameAPICooldownDocumentation.lua:281-319`). Blizzard's own untainted code may pass secret
values straight through; **addon code may not**. Passing one raises, and because
`UpdateButtonCooldown` runs first in `addon:set_key`, that error takes the whole refresh loop
with it.

**The addon-safe pattern.** Read only the `NeverSecret` booleans to decide *whether* to draw,
and obtain the timings as an opaque duration object:

```lua
-- C_ActionBar.GetActionCooldownDuration carries no SecretWhenCooldownsRestricted,
-- so the handle it returns is not itself secret and may be passed through.
if C_ActionBar.GetActionCooldown(slot).isActive then
    cooldown:SetCooldownFromDurationObject(C_ActionBar.GetActionCooldownDuration(slot))
else
    cooldown:Clear()
end
```

Note that Blizzard's own action bars do **not** use duration objects -- being untainted, they
read `isActive` and pass the possibly-secret numbers directly to `SetCooldown`
(`Blizzard_ActionBar/Shared/ActionButton.lua:845-867`, in Forever `:889-911`). That code is
identical across all five dumps, apart from line endings, and is therefore *not* a template
an addon can copy.

**Deciding which path to take.** The duration-object APIs
(`GetActionCooldownDuration`, `GetActionChargeDuration`, `GetActionLossOfControlCooldownInfo`,
`SetCooldownFromDurationObject`) are documented in **all five** dumps, so their presence says
nothing about whether secret values are in play. Use `C_Secrets` instead
(`SecretPredicateAPIDocumentation.lua`):

- `C_Secrets.HasSecretRestrictions()` -- false on Classic, i.e. the numeric path is safe
- `C_Secrets.ShouldCooldownsBeSecret()` -- whether cooldown queries generally produce secrets
- `C_Secrets.ShouldActionCooldownBeSecret(actionID)` -- per-slot

**Deprecated names.** `Blizzard_DeprecatedActionBar/Deprecated_ActionBar.lua` is identical on
**all five** clients ("Deprecated in 12.0.0"): the bare action bar globals -- `HasAction`,
`GetActionTexture`, `GetActionBarPage`, `GetBonusBarOffset`, `IsUsableAction`,
`IsActionInRange`, `IsAttackAction`, `IsCurrentAction`, `IsAutoRepeatAction`,
`IsEquippedAction`, `GetActionCooldown`, `GetActionCharges`, `GetActionCount`, ... -- exist
only as forwarders to `C_ActionBar` there. The file returns early unless
`GetCVarBool("loadDeprecationFallbacks")`, and its TOC says the functions "will be removed at
the next expansion". The same holds for `IsSpellKnown` on the Classic clients
(`Blizzard_DeprecatedSpellBook`, forwarding to
`C_SpellBook.IsSpellInSpellBook(id, Player, false)`), and for
`C_ActionBar.GetActionLossOfControlCooldown`.

The CVar defaults to on and is not saved, so today the forwarders are normally there -- but
KeyUI must not depend on them: without `HasAction`/`GetActionTexture` every key is empty.
`Core.lua` and `Frames/ActionButton.lua` therefore bind file-local names to the `C_ActionBar`
functions (the files of `Core/` take them from `Core.lua` through `addon.internal`) (all present in the five `GlobalAPI.lua` dumps), keeping the global only as a
fallback, and the Classic spell menu calls `IsSpellInSpellBook` directly. The headless
harness runs without the forwarders by default (`KEYUI_DEPRECATION_FALLBACKS=1` adds them).
To find other dependencies of this kind, look for globals that are defined only under
`API/*/Blizzard_Deprecated*`.

### Combat Lockdown, Bindings and Clicks on KeyUI Keys

**Reading is free, writing is not.** `GetBindingAction` is a plain global: it is not
protected and appears in none of the 12.x secret annotations, so KeyUI may read bindings in
combat on every client. What combat lockdown blocks is writing: `SetBinding`, `SetAttribute`
on secure frames, and `Show`/`Hide`/`SetPoint` on frames that are or parent secure buttons.
KeyUI asks `GetBindingAction` afresh on every refresh. 4.4.0-beta1 cached key → action and
relied on `UPDATE_BINDINGS` to drop the cache, so a single missed event froze a key on its old
binding; only `binding_info_cache` (binding string → pattern, label) remains, dropped on
`UPDATE_BINDINGS` and whenever the pattern list changes.

**What follows that:**

- `UPDATE_BINDINGS` redraws only the keys whose binding changed (`refresh_changed_bindings`).
  It does not go through `refresh_layouts`, which is deferred in combat, so binding changes
  made during a fight (override bindings from Clique, vehicles, other addons) show at once.
- Every KeyUI key is a `SecureActionButtonTemplate`, and its `type`/`action` attributes can
  only be written out of combat. `addon:SyncSecureAttributes` is the only writer. With
  "Detect Modifier" on and no modifier checkbox pinned, it writes all eight modifier layers
  ahead of time as prefixed attributes (`shift-type*`/`shift-action*`,
  `alt-ctrl-type*`/`alt-ctrl-action*`, ...; the bare layer stays `type`/`action`).
  `SecureButton_GetModifiedAttribute` then picks the right one per click, in combat too.
- **The `*` is required.** A click asks `GetAttribute(prefix, name, suffix)`, which tries
  `prefix..name..suffix`, `"*"..name..suffix`, `prefix..name.."*"`, `"*"..name.."*"` and
  then the bare `name` (warcraft.wiki.gg, API Frame:GetAttribute) -- never `prefix..name`
  alone. 4.4.0-beta1 wrote `shift-type`/`shift-action`, which no click ever read: a
  Shift+click fell through to the bare layer's `type`/`action`. The names live in one place,
  `addon.SECURE_MODIFIER_LAYERS` (`Frames/ActionButton.lua`), as `type_attr`/`action_attr`.
- Layers without a slot get `<prefix>type* = ATTRIBUTE_NOOP`, because
  `SecureActionButtonMixin:CalculateAction` would otherwise fall back to slot 1. Every prefix
  carries `<prefix>type2 = ATTRIBUTE_NOOP`: that exact name is the first one a right-click
  tries, so it wins over `<prefix>type*` and right-click never uses an action (4.3.1 set only
  the bare `type2`, so Shift+right-click used the action).
- Syncs run one frame after a structural refresh, at `PLAYER_REGEN_DISABLED` (before
  lockdown starts) and at `PLAYER_REGEN_ENABLED`.
- **Known limitation:** paging during combat (druid forms, stealth, Bartender/Dominos/ElvUI
  paging, vehicles) changes which slot a key shows, and KeyUI draws that, but a click still
  uses the slot from the last sync until combat ends. Fixing that would mean delegating
  the click to the real action button (`type = "click"`), which is a separate change.

**Controls that only work out of combat.** With combat mode "Stay open" the whole UI stays
reachable during a fight. Everything that moves, scales or hides a device frame or a key
(size slider, dragging the controller frame, Edit Layout and the edit-mode drag/delete),
and every `SetBinding`/`SaveBindings` from the right-click menu (`#nocombat`), goes through
`addon:IsBlockedByCombat()` first: it refuses during lockdown and prints one chat line per
fight. The settings reset and the profile import refuse as well; both close and rebuild
KeyUI. Keyboard and mouse frames check `InCombatLockdown()` before `StartMoving` directly.
A drag that is still going on when combat starts is ended from `PLAYER_REGEN_DISABLED`
(`addon:StopAllFrameDrags`); `StopMovingOrSizing` is refused once lockdown has begun.
Key Style (issue #77) swaps the backdrop of the secure keyboard keys, so a change during a
fight is stored at once but drawn by `FlushDeferredUiUpdates` when it ends; Key Opacity uses
`SetAlpha`, which is not protected, and applies at once.

**Mouseover Cast on spell keys (issue #76).** Blizzard's "Mouseover Cast" option only works
on its action buttons: they set `checkmouseovercast`, and `SecureButton_GetModifiedUnit`
(`Blizzard_FrameXML/SecureTemplates.lua`, all five clients) then takes the unit under the
pointer if `enableMouseoverCast` is on, the `MOUSEOVERCAST` modifier (if any) is held and the
spell is helpful or harmful as fits. A key bound straight to `Spell <name>` (what KeyUI's
spell menu writes for a key without an action button) is cast by the client and always takes
the normal target. `MouseoverCast.lua` makes such keys behave as on a bar:

- A hidden `SecureActionButtonTemplate`, `KeyUISpellCast`, registered for down and up clicks
  (`ActionButtonUseKeyDown` picks the edge). Each spell string is a button name: a CLICK
  binding's button gets the attribute suffix `-<button>`, so `*type-<spell> = "macro"` and
  `*macrotext-<spell> = /cast [mod:shift,@mouseover,harm][] Fireball(Rank 1)` (`help`/`harm`
  from `C_Spell.IsSpellHelpful`/`IsSpellHarmful`, `mod:` only with a modifier set).
- While the option is on, every key bound to a spellbook spell (bare name or `Name(Rank n)`,
  found with `GetBindingKey`) gets a session-only `SetOverrideBindingClick` to that button.
  The saved binding stays `Spell <name>`: without KeyUI, or with the option off, the key
  casts as before. Spells that are neither helpful nor harmful keep their plain binding.
- Passes run on login, `UPDATE_BINDINGS`, `SPELLS_CHANGED` (the spellbook is reloaded even
  while KeyUI is closed), and `CVAR_UPDATE` for the option. Each pass changes only what
  differs from the overrides already set, so the `UPDATE_BINDINGS` its own writes cause ends
  quietly. Overrides and attributes are protected: in a fight a pass waits for
  `PLAYER_REGEN_ENABLED`, and the overrides already set keep working meanwhile.
- `lookup_binding` (Core/Bindings.lua) reads `CLICK KeyUISpellCast:<spell>` as `Spell <spell>`, so the
  key's icon, label, tooltip and report stay those of the spell. A binding changed in a fight
  shows the old spell until the fight ends, which is what the key casts until then.
- `/keyui report` shows `mouseover=<on|off> routed=<keys>` (` pending` while a pass waits).

**Keys never take key input while locked.** A key that takes keyboard input swallows it
(it does not propagate), so no binding fires. Since 4.4.0-beta1 every key gets its
`OnKeyDown`/`OnMouseWheel`/`OnGamePadButtonDown` handler at creation; beta4 on Forever
then lost every keypress while KeyUI was open, until each key had swallowed one ("no
input for the first 30 seconds"). Nothing documents whether setting such a handler turns
the input on, so KeyUI does not rely on either answer: `InstallKeyEditHandlers` switches
input off right after setting them, and `addon:ReleaseKeyCapture()` switches it off on
every key when KeyUI opens, when a device leaves edit mode and at combat start. Only the
key hovered in edit mode takes input. The harness assumes the pessimistic answer and
checks this; `/keyui report` shows `capture=<keys taking input> keypress=<on|off>`.

**Secret strings.** `C_ActionBar.GetActionDisplayCount` is `SecretWhenCooldownsRestricted`
and returns a secret string in combat. It goes to `SetText` untouched (which accepts
secrets) -- no `or ""`, no comparison.

**Popups.** Blizzard pools its popups and applies `maxLetters` only when a dialog defines
it (`GameDialog.lua`, all five clients), so every KeyUI popup with an edit box sets one
(0 = no limit for import/export strings). Dialog text is a format string
(`SetFormattedText`): user text such as a layout name goes in as `text_arg1`, never
concatenated into `text`.

**Closed means idle.** Only start-up, integration loading, combat transitions and binding
events stay registered while KeyUI is closed; everything else is registered in
`addon:on_open_state_changed`. Anything those events keep current (bonus bar offset, action
bar page, held modifiers, charge/LoC cooldowns, flash, pet autocast, equipped border) is read
again when KeyUI opens. Hiding UIParent (Alt+Z, cinematics) fires `OnHide` on KeyUI's frames
too; that is not a close, and the hooks in `get_*_frame` skip it while the frame itself is
still shown.

**Overlays belong to the slot.** Charge and loss-of-control cooldowns, attack flash, equipped
border, pet autocast and proc glow follow events of their own, but those only reach keys that
show the action at that moment. `set_key` therefore ends with `addon:UpdateButtonOverlays`,
which asks for the state of the slot the key shows now (for procs
`C_SpellActivationOverlay.IsSpellOverlayed`, on all five clients). A new overlay goes in there.

**Profile import.** Device frames save their position in `OnHide`, so the import hides them
before it replaces `keyui_settings`. LibDBIcon keeps the minimap table it was registered with:
replace its content, never the table. Widgets that read their settings when they are built
(Controls window, layout menus) are discarded and built anew.

**Suspended: hidden and due back.** `keyui_settings.combat_mode` says what an open KeyUI
does when combat starts: `"close"` (default), `"hide"` or `"stay"`. The old boolean
`stay_open_in_combat` is migrated in `InitializeGeneralSettings` (`true` to `"stay"`,
`false` to `"close"`); it wins over `combat_mode` whenever it is present, because an imported
profile has been normalised, and so given a `combat_mode`, before the migration runs. (A
KeyUI from before the combat modes writes the old key again, so going back to it and
forward once more ends on Close or Stay open, whatever was chosen in between.)

`"hide"` is built on `addon:Suspend()` / `addon:Resume()` (Core/Combat.lua, "Suspend and
resume"), called at the start and the end of a fight. Suspended is a third state next to
open and closed:

- The frames are hidden inside the `PLAYER_REGEN_DISABLED` handler, like a close, and
  `addon.open` is false, so a suspended KeyUI is as idle as a closed one. `addon.suspension`
  holds what was up (device frames, the Controls window) and whether the fight is still on.
  The `KEYUI_LAYOUT_OVERWRITE` popup is hidden with the rest, which runs neither button.
- The hide is not a close: `on_frame_hide` returns while `addon.suspension` is set, so the
  discard a close runs does not happen. A layout edit stays in memory as it is (moved and
  removed keys, lock and edited flags, the name typed so far).
- After the fight KeyUI comes back after `RESUME_DELAY` (1.5 s), dead or alive. A second
  pull within that time calls the return off. `addon:ResumeNow` shows the snapshot's
  devices (not the `show_*` settings) and runs what opening runs (`addon:RefreshAfterOpen`).
- The minimap button during the fight, or switching the mode to Close, sets
  `suspension.held`, and nothing comes back by itself. Opening KeyUI by hand always resumes.
- An edit that was going on is asked about (`addon:ShowEditResumePrompt`, Frames/LayoutEdit.lua):
  "Resume Editing" or "Discard". It is KeyUI's own frame, not a `StaticPopup`: the client
  calls a popup's `OnCancel` for ESC, a timeout and another popup taking its place, so a
  discard could happen without a click. Until the answer the keys take no key input and
  cannot be dragged (`addon:IsEditResumePending`). Closing KeyUI with the question
  unanswered keeps the edit, and the question returns with the next open.
- `Suspend` refuses in combat lockdown (nothing can be hidden then) and the caller closes
  as before; `ResumeNow` refuses as well and the end of the fight tries again.
- Nothing is saved: after `/reload` or a logout KeyUI is closed.

**Icons that arrive late.** Item and spell textures can be missing on the first query.
State events get the light `refresh_icons` pass rather than a full `set_key`, so that pass
also rebuilds a key whose icon is hidden while its slot, spell or macro now has a texture
(`addon:IconBecameAvailable`).

### Headless Harness (`tools/harness`)

Nobody can test in-game before a release, so `tools/harness/check.sh` runs KeyUI under plain
Lua 5.1 in a stand-in client (`wow.lua`) through a fixed session (`run.lua`): open,
modifiers, paging, bonus bar, slot and binding changes, late icons, Bartender paging, Alt+Z,
combat (staying open, closing, hiding and coming back), reopening, `/keyui report`. After each step every visible
bound key is compared with what the game state says it should show and what a click should
use. Lua errors and calls the client would block in combat count as failures. It runs on all
five client flavors in `pr-check.yml` and, as the last gate before an upload, in `release.yml`.

After the session come the scenarios in `tools/harness/scenarios/`, each on a fresh copy of the
addon with a login of its own (`scenario.lua`): first start, slash commands, imports, the kinds
of binding, input and edit mode, menus, layouts, saved positions, the Controls window, Options,
the minimap button and the overlays (cooldowns, charges, counts, range, Assisted Combat). A new
check goes into a scenario; the session stays as it is, because `diff` replays it.

- `tools/harness/check.sh` -- check the working tree (exit 1 on any problem). Before the
  session it compares `KeyUI.toc` with the Lua files (a file the TOC does not name never
  loads) and looks for undefined globals (`tools/globals-check.lua`, the luacheck rule
  without luacheck)
- `tools/harness/check.sh cover [file]` -- how many lines of each addon file the session and
  the scenarios run; with a file, the lines of it that never ran
- `tools/harness/check.sh diff [ref]` -- what each step shows in `ref` (default: latest
  release tag) versus the working tree, for reviewing behaviour changes before a release.
  Both sides run the harness of `ref`, so the session is the same and only the addon code
  differs; steps the working tree adds are left out (`check` covers them). The old code
  would fail a new step, and a step that errors halfway (e.g. inside `H.enter_combat()`)
  leaves its state behind for the steps after it. `KEYUI_DIFF_HARNESS=head` runs both trees
  through the working tree's harness instead, for a change that needs a stand-in only the
  new harness has; a `ref` without `tools/harness` falls back to it too

The stand-in models visibility (`IsShown` vs `IsVisible`, `OnShow`/`OnHide` through
ancestors), protected frames in combat (including `StartMoving`, `SetBinding` and
`SaveBindings`), override bindings (also protected), the `GetAttribute(prefix, name, suffix)`
lookup with the `-<button>` suffix of named CLICK buttons, secure click resolution,
pooled popups (inherited letter limit, formatted text), the Gamepad atlases missing on
Anniversary and Classic Era, and menu entry texts (a table or other non-string where the
client's `SetTextToFit` expects text is a failure, issue #86). The session also uses the Controls window during combat,
pins Shift with its checkbox and opens Edit Layout, exports a profile, deletes a layout
named with a `%`, saves a layout on each device (a key showing a movement arrow keeps its
full icon size), tries the built-in layout names, reopens a
custom layout that shares a built-in name as after `/reload`, saves over custom layouts
(the one being edited, another one confirmed and cancelled), reopens a layout saved with
an arrow's shrunken icon size, turns Fill Gaps on (with a key
deleted and the keys rebuilt), steps through the three Frame Buttons modes (with the
pointer on the keyboard, in its arrow menu and away), uses `/keyui controls` and
`/keyui options`, also in combat, lists interface bindings in the right-click menu (a
Blizzard category with its global string, `ADDONS`, and an addon category named after its
own global frame), and switches Key Style and Key Opacity (from the arrow
menu, on a bigger layout and in combat, where the style waits for the fight to end), and
turns Mouseover Cast on and off for keys bound straight to a spell (with a modifier key, a
binding changed in combat, a spell learned while KeyUI is closed). It
unticks a device in Options, closes the other two and starts a fight (the device left on
screen has to close), and starts combat during a frame drag and a key drag. For the
combat modes (issue #82) it migrates the old setting (also from an imported profile) and
goes through "Hide, then reopen": state changed during the fight, a closed device and the
Controls window, the minimap button and `/keyui` during the fight, a second pull within
the delay, a layout edit (question, Resume Editing, the name dialog, Discard, closing with
the question up, the overwrite popup up, a profile import), lockdown arriving before the
event, the Options entry
(the stand-in's proxy settings run their setters), mode switches during a fight, a
Mouseover Cast binding changed while hidden and a Full Reset while held back with an edit. It
picks menu entries after Shift was let go, follows a proc and an equipped item through a
modifier change, reopening and Action Bar Mode, imports and copies controller layouts, and
imports a profile with other positions, minimap button, ESC setting and key style. The stand-in runs timers at once, so the length of the
delay is not covered. It
does not model rendering or real API return values beyond what the
session sets up. Secret values are modelled for the five APIs named above: on Retail and
Forever the timings and the display count are secret while `H.state.combat` is set, every
operation on one raises, `SetCooldown` refuses them and `SetText` and duration objects take
them. Two things plain Lua cannot refuse stay unchecked: a test for truth (`if secret then`)
and `==` against a plain value. `H.frame` ticks every visible frame with an `OnUpdate`
script or `OnUpdate` hooks, as the client does. A green run says the logic holds for these
steps, not that the client agrees -- testers' `/keyui report` stays the final word.

### Lint (`luacheck`)

`.luacheckrc` runs luacheck 1.2.0 over KeyUI's own Lua (not `Layouts/`, `Libs/`, `API/`);
`pr-check.yml` runs it as its own job. Run it from the repository root: `luacheck .`

The useful warning is *accessing undefined variable*. `tools/luacheck/wow_globals.lua` lists
the WoW globals KeyUI reads, each with the clients that define it. It is generated, not
written by hand:

```sh
tools/update-api.sh resources        # once, fetches the resource files below
luajit tools/luacheck-globals.lua    # rewrites tools/luacheck/wow_globals.lua
```

The generator collects names from all five `_resources` folders (GlobalAPI, FrameXML, Frames,
Mixins, LuaEnum, GlobalStrings) and from top-level assignments in the UI source, then keeps the
ones KeyUI uses. It prints the names that some client lacks (today only the Classic spell
globals, all behind `API_COMPAT`) and those no client defines, which stay luacheck errors.
Names defined only by the `Blizzard_Deprecated*` forwarders go into a separate `deprecated`
list that `.luacheckrc` allows in `Core.lua`, `Core/Overlays.lua` and `Frames/ActionButton.lua` only, where they
are fallbacks behind `C_ActionBar` (see "Deprecated names" above). Action buttons
(`ActionButton1`, `MultiBar5Button1`, ...) are created from name prefixes in Lua, so no
resource lists them; `.luacheckrc` builds them for `Mappings.lua`.

`tools/harness/wow.lua` sets the globals it emulates and is allowed to. It must not use
`allow_defined`: luacheck shares implicitly defined globals between all files of a run, which
would hide undefined globals in the addon.

### Example: Spellbook Loading

`addon:load_spellbook` (Core/ContextMenu.lua), shortened:

```lua
if API_COMPAT.has_modern_spellbook then
    -- Retail, Forever: C_SpellBook
    for i = 1, C_SpellBook.GetNumSpellBookSkillLines() do
        local skillLineInfo = C_SpellBook.GetSpellBookSkillLineInfo(i)
        local offset, numSlots = skillLineInfo.itemIndexOffset, skillLineInfo.numSpellBookItems
        for j = offset + 1, offset + numSlots do
            local info = C_SpellBook.GetSpellBookItemInfo(j, Enum.SpellBookSpellBank.Player)
            -- info.name, info.spellID, info.subName (the rank), info.isPassive
        end
    end
elseif API_COMPAT.has_legacy_spell_api then
    -- MoP, Anniversary, Classic Era: the spellbook globals
    for tabIndex = 1, GetNumSpellTabs() do
        local name, _, offset, numSlots, _, offSpecID = GetSpellTabInfo(tabIndex)
        -- off-spec tabs are skipped (offSpecID is 0 on a normal tab on Anniversary, not nil)
        for slotIndex = offset + 1, offset + numSlots do
            local spellType, spellID = GetSpellBookItemInfo(slotIndex, "spell")
            -- "SPELL" and "FUTURESPELL" only; the name from GetSpellInfo(spellID), the rank
            -- from the second return of GetSpellBookItemName(slotIndex, "spell")
        end
    end
end
```

## Texture System

### Retail vs Classic Textures

**Retail and Forever (`USE_ATLAS`, i.e. `isModern`):**
- Uses `SetAtlas(atlasName)` with the name of an entry in Blizzard's atlases
- Example: `texture:SetAtlas("Minimal_SliderBar_Button_Left")`
- Where KeyUI cuts the pieces itself (the glow border), `SetTexture` with Blizzard's own file:
  `texture:SetTexture("Interface/TutorialFrame/UIFrameTutorialGlow")`

**Classic (Classic Era, Anniversary, MoP):**
- Uses `SetTexture(filePath)` with extracted BLP files, plus `SetTexCoord` for the piece
- Example: `texture:SetTexture("Interface\\AddOns\\KeyUI\\Media\\Atlas\\uiframetutorialglow")`

### Texture Files in Media/Atlas/

These files are **extracted from Retail** and bundled for Classic compatibility:

| File | Size | Purpose |
|------|------|---------|
| `combatassistantsinglebutton.blp` | 8.4 MB | Action bar button styling |
| `128redbutton.blp` | 4.2 MB | Exit, arrow, and menu button states |
| `newplayerexperienceparts.blp` | 2.1 MB | Tutorial pointer arrows |
| `redbutton2x.blp` | 132 KB | Close button states |
| `dropdown.blp` | 67 KB | Button dropdown styling |
| `uiframetabs.blp` | 67 KB | Tab button textures |
| `editmodeui.blp` | 34 KB | The arrows in "Expand options" / "Collapse options" of the Controls window |
| `uiframetutorialglow.blp` | 5 KB | Glow border effects |
| `minimalsliderbar.blp` | 5 KB | Slider controls |
| `uiframetutorialglowvertical.blp` | 2 KB | Vertical glow effects |

Ten files, 15.0 MB; the first three are 14.7 MB of that.

### Example: Conditional Texture Loading

```lua
local USE_ATLAS = addon.VERSION.USE_ATLAS

local GLOW_TEXTURE = USE_ATLAS
    and "Interface/TutorialFrame/UIFrameTutorialGlow"
    or "Interface\\AddOns\\KeyUI\\Media\\Atlas\\uiframetutorialglow"

local texture = frame:CreateTexture(nil, "BORDER")
texture:SetTexture(GLOW_TEXTURE)
texture:SetTexCoord(0.03125, 0.53125, 0.570312, 0.695312)
```

## UI Templates

### Blizzard Templates Availability

| Template | Retail/Forever | Classic | Fallback |
|----------|--------|---------|----------|
| `PanelTabButtonTemplate` | ✅ | ✅ (but styled differently) | `addon:CreateTabButton()` |
| `PanelTopTabButtonTemplate` | ✅ | ✅ (but styled differently) | `addon:CreateTopTabButton()` |
| `Tutorial_PointerDown` | ✅ | ❌ | Manual texture construction |
| `Tutorial_PointerLeft` | ✅ | ❌ | Manual texture construction |

Both tab templates exist in all five `_resources/Templates.lua` dumps today. KeyUI still
uses its own tabs on Classic (`USE_ATLAS` is false there), because they draw from the
bundled Retail art in `Media/Atlas/`.

### Atlases on Classic

`SetAtlas` is only used on the Mainline client, but the controller key glyphs
(`addon.playstation_buttons`, `xbox_buttons`, `deck_buttons` in `Mappings.lua`) are shown
as `|A:name:32:32|a` markup on every client. MoP Classic has all `Gamepad_*` atlases;
Anniversary and Classic Era have none, and markup for an unknown atlas draws nothing.
`update_button_key_text` therefore asks `C_Texture.GetAtlasInfo` (present on all five
clients) once per name and keeps the text label where the atlas is missing.

### Creating Version-Agnostic Buttons

```lua
local USE_ATLAS = addon.VERSION.USE_ATLAS

if USE_ATLAS then
    -- Retail: Use Blizzard template
    button = CreateFrame("Button", nil, parent, "PanelTabButtonTemplate")
else
    -- Classic: Use custom implementation
    button = addon:CreateTabButton(parent)
end
```

### Custom Implementations (UIHelpers.lua)

KeyUI provides custom fallback implementations for Classic:

- `addon:CreateTabButton(parent)` - Standard horizontal tabs (the Controls window)
- `addon:CreateTopTabButton(parent)` - Top-anchored tabs (75% height, flipped TexCoords);
  both come from one builder, `create_tab_button(parent, top)`
- `addon:SetTabButtonActive(button, active)` - the lit or the resting look of a tab, for
  Blizzard's templates and KeyUI's own tabs alike
- `addon:CreateDeviceTopTabs(frame, device)` - Close, Controls and Options on top of the
  keyboard and the controller frame
- `addon:CreateCloseButton(parent)` - Close button with 4 states
- `addon:CreateExitButton(parent)` - Exit button using 128redbutton atlas
- `addon:CreateArrowUpButton(parent)` - Arrow menu button using 128redbutton atlas
- `addon:create_glow_border(frame)` / `addon:CreateGlowFrame(parent, options)` - Tutorial
  glow border effect, and a frame that wears it
- `addon:CreateStyledButton(parent, options)` - Styled dropdown-style buttons
- `addon:SetTexture(texture, atlasName, filePath, texCoords)` - an atlas entry on the
  Mainline client, the bundled file and its coordinates elsewhere

## Testing Checklist

`tools/harness/check.sh` runs on all five clients and covers what used to be ticked off here
by hand: the addon loads without Lua errors, only templates the client has are created, the
spellbook is read through the API the client has, bindings resolve to the right slots (bars
1-8 on the Mainline client), nothing protected is called in combat, cooldowns and charges
take secret values, and the Assisted Combat mark shows where the client has the feature.

The harness draws nothing and its API returns are made up. Before a release, in the game:

**Retail and Forever**
- [ ] The addon is not listed as out of date
- [ ] Tabs, close buttons, slider arrows and the tutorial arrows are drawn (atlas entries and
      `Tutorial_Pointer*`, no bundled BLP file)
- [ ] KeyUI appears in the game's Options under AddOns
- [ ] Cooldowns and charges run on the keys during a fight, with no secret-value error
- [ ] Cast animations play on the keys (`ActionButtonSpellFXTemplate`)

**MoP Classic, Anniversary and Classic Era**
- [ ] Tabs, close buttons, slider arrows, the glow border and the tutorial arrows are drawn
      from `Media/Atlas/` (no green or missing texture)
- [ ] The spell list of the right-click menu matches the spellbook, with ranks where a spell
      has several
- [ ] Controller keys show glyphs on MoP Classic and text labels on Anniversary and Classic Era
- [ ] Anniversary: the Assisted Combat entry stays away without an error while
      `C_AssistedCombat.IsAvailable()` is false

### Addon Integration Regression Tests

Frame names and binding formats are hard-coded in `Core/Bindings.lua` (the
`addon_pattern_registry` table), so they need re-checking after every major patch. Last verified 2026-09-22 against:

| Addon | Source checked | Pattern still valid |
|---|---|---|
| Dominos | `tullamods/Dominos` @ 3830240 (2026-08-12) | yes - `CLICK %s:HOTKEY` (`core/bindableButton.lua:4`), buttons named `DominosActionButton%d` (`bars/actionBar/buttons.lua:5`) |
| ElvUI | `tukui-org/ElvUI` @ a739a68 (2026-09-22) | yes - bars `ElvUI_Bar%d`, buttons `%sButton%d` (`Game/Shared/Modules/ActionBars/ActionBars.lua:413,435`) |
| Bartender4 | `Nevcairiel/Bartender4` @ 763e807 (2026-08-23) | yes - `CLICK BT4Button%d:Keybind` and `CLICK BT4StanceButton%d:LeftButton` (`Bartender4.lua:85,92`) |
| OPie | not checked - not published on GitHub | unverified |

Notes from that pass:

- ElvUI maps its bars to very different binding prefixes: bar1 uses `ACTIONBUTTON`, bar2 and
  bars 7-10 use `ELVUIBAR%dBUTTON`, and bars 3-6 and 13-15 borrow `MULTIACTIONBAR1-7BUTTON`
  (`ActionBars.lua:88-100`). `Mappings.lua` covers `MULTIACTIONBAR1BUTTON` through
  `MULTIACTIONBAR7BUTTON`, so bars 13-15 resolve.
- Dominos migrates its own bindings from `:LeftButton` to `:HOTKEY` (`Dominos.lua:341-348`),
  which is why both forms must keep resolving.
- Resolution goes through `addon:resolve_addon_slot`, which prefers live frame attributes over
  the name patterns. The patterns only have to yield a frame name that exists.

#### Dominos (verified against 3830240, 2026-08-12)
- [ ] Binding format `CLICK DominosActionButtonN:HOTKEY` resolves to a valid slot
- [ ] Binding format `CLICK DominosActionButtonNHotkey:HOTKEY` resolves to the same slot
- [ ] Binding format `CLICK MultiBarRightActionButtonNHotkey:HOTKEY` resolves to the expected slot
- [ ] Binding format `CLICK MultiBarLeftActionButtonNHotkey:HOTKEY` resolves to the expected slot
- [ ] Binding format `CLICK MultiBarBottomRightActionButtonNHotkey:HOTKEY` resolves to the expected slot
- [ ] Binding format `CLICK MultiBarBottomLeftActionButtonNHotkey:HOTKEY` resolves to the expected slot
- [ ] Binding format `CLICK MultiBar5ActionButtonNHotkey:HOTKEY` resolves to the expected slot
- [ ] Binding format `CLICK MultiBar6ActionButtonNHotkey:HOTKEY` resolves to the expected slot
- [ ] Binding format `CLICK MultiBar7ActionButtonNHotkey:HOTKEY` resolves to the expected slot
- [ ] Binding format `ACTIONBUTTONN` resolves to the live Dominos action slot for bar 1-12
- [ ] KeyUI shows the action icon for both Dominos binding formats
- [ ] Label regression: Dominos bar 1 (`DominosActionButton1-12`) shows `Dominos Action Button N` (not generic `Action Button N`)
- [ ] Drag & drop from KeyUI onto Dominos-bound keys works for both formats
- [ ] Repro test: pick up an action from a Dominos key and place it onto an empty Dominos key, icon appears on the real Dominos button immediately
- [ ] Repro test: pick up icon from a Dominos key and drop it back on the same key, icon remains visible and slot remains stable
- [ ] Fallback regression: when a CLICK binding cannot resolve via live frame attributes, fallback slot equals the frame-attribute slot for the same button
- [ ] Fallback regression: `frame_attr_chain` and numeric/MultiBar fallback produce the same final slot for equivalent Dominos bindings

#### Combat and refresh paths
- [ ] `/keyui perf on`, combat mode "Stay open", 60 s on a training dummy: `refresh_keys` only counts structural changes (page, form, slot, bindings), not one per cast
- [ ] Icons still follow: talent replacement spells, macro icon edits, macros with conditions, druid forms, stealth, vehicle/skyriding, pet bar, Bartender/Dominos/ElvUI paging
- [ ] A binding changed in combat (Clique hover-cast, vehicle) shows at once
- [ ] Shift+click on a key in combat uses the Shift layer's action; a layer without an action does nothing (not slot 1); right-click with or without modifiers never uses an action
- [ ] Shift into Cat Form in combat, leave combat, click key 1: the Cat Form slot is used
- [ ] With KeyUI closed in combat, the Retail AddOn performance view shows no KeyUI CPU
- [ ] Reopening after a closed fight: modifiers, page, cooldowns, charge/LoC, flash and equipped border are right
- [ ] No `ADDON_ACTION_BLOCKED` (BugSack, `/console taintLog 1`)
- [ ] Combat mode "Stay open" + "Close on ESC": ESC during combat does nothing to KeyUI and raises nothing; after combat ESC closes it again
- [ ] Hovering mouse and controller keys in combat raises nothing; in locked mode a keypress over any key goes to the game, also after an edit session
- [ ] `/reload`, open KeyUI without moving the pointer over it, press a movement key or an ability at once: it works; `/keyui report` with KeyUI open shows `capture=0`
- [ ] Edit Layout, hover a key, Cancel or Save without leaving the key: keypresses reach the game again at once
- [ ] Edit mode, all three devices: hover a key, leave, hover again, press a key: the key is renamed
- [ ] Untick "Show Mouse" in Options with KeyUI open, close the keyboard with its Close button, start a fight: the mouse window closes too, and before the fight its keys still follow page and modifier changes
- [ ] Start a fight while dragging a KeyUI window, and while dragging a key in edit mode; release the button during the fight: no `ADDON_ACTION_BLOCKED`, nothing sticks to the pointer
- [ ] Combat mode "Stay open", in a fight: size slider, dragging the controller frame, Edit Layout and right-click → Unbind each print "This can't be changed during combat." once and raise nothing
- [ ] Tick Shift in Controls, click Edit Layout: the keys leave the Shift layer at once, and stay on the base layer after Cancel
- [ ] After using a Blizzard dialog with a name field (pet rename, guild bank tab), Import Profile still accepts a full profile string
- [ ] Anniversary and Classic Era: controller layout keys show text labels (PAD1, ...), not blanks; Retail, Forever and MoP show the glyphs
- [ ] A custom layout named with a `%` can be deleted
- [ ] Closing the Controls window while editing the mouse or controller layout discards those edits
- [ ] Saving, renaming or copying a layout as `QWERTZ_100%`, `Layout_4x3` or `xbox` is refused with a chat line; the Save Layout dialog stays open
- [ ] Importing a layout string named like a built-in layout stores it as `<name> (2)`
- [ ] A custom layout saved under a built-in name with an older KeyUI is still shown after `/reload`
- [ ] Saving under the name of another custom layout asks "Replace it?"; Cancel returns to the name dialog; saving the edited custom layout under its own name does not ask
- [ ] W bound to Move Forward (arrow icon): save a custom keyboard layout, rename W to CTRL-F2 in Edit Layout and bind an ability to it: the ability's icon fills the key like its neighbours (issue #83)
- [ ] A custom keyboard layout saved with an older KeyUI whose keys show a small icon with a wide margin: after the update those keys show full-size icons; the Tartarus thumbpad keys keep their smaller icons

#### Fill Gaps, Frame Buttons, Key Style and Key Opacity (issue #77)
- [ ] Tartarus V2, arrow menu: Background off, Fill Gaps on. Walking around, no game world shows between neighbouring keys; the area outside the keys stays see-through
- [ ] Fill Gaps on: Edit Layout, drag a key and Shift+click another away: the plate moves with the dragged key and leaves with the deleted one; Cancel brings both back
- [ ] Fill Gaps on, Background on again: the frame looks exactly as before (no dark rim)
- [ ] Frame Buttons "Transparent" (default): the buttons look as in the last release
- [ ] Frame Buttons "Mouseover only" (arrow menu → Buttons, or Options): the buttons on the keyboard, mouse and controller windows are gone until the pointer is over the window; moving up onto them keeps them; the arrow menu stays usable while open; they leave again with the pointer
- [ ] Frame Buttons "Hidden": no buttons at all, a chat line names `/keyui options` and `/keyui controls`; both work, `/keyui controls` again closes the Controls window; Options → Frame Buttons brings them back
- [ ] All three modes on Retail and on Classic Era (Atlas tabs and KeyUI's own tabs); switching modes in combat raises nothing
- [ ] Full Reset puts Frame Buttons back to "Transparent" and Fill Gaps off; importing a profile applies the Frame Buttons mode it carries
- [ ] Key Style "Keycap" (default): the keyboard looks as in the last release
- [ ] Key Style "Flat" (keyboard arrow menu → Key Style, or Options → Keys): no rounded keycap edge and no strip below the icon; ability icons fill their key (square and centred on Space, Shift, Enter); the red unbound-key marking and the yellow held-modifier marking fill the key; W/A/S/D keep their small arrows; cooldown swipes, charges and the proc glow cover the icon exactly
- [ ] "Flat" on the Tartarus V2: the thumbpad keys show their icons filling the small keys too
- [ ] Switching Key Style in combat ("Stay open in combat") raises nothing; the keys change when the fight ends
- [ ] Options → Key Opacity at 50%: keys on the keyboard, mouse and controller windows are see-through, the frame buttons, menus and tooltips are not; it also changes in combat; switching to a bigger layout keeps the opacity on every key
- [ ] Full Reset puts Key Style back to "Keycap" and Key Opacity to 100%; a profile with a style or opacity KeyUI does not know imports as "Keycap" and 100%
#### Mouseover Cast on spell keys (issue #76)
Set a key to a spell through KeyUI's right-click menu on a key that has no action button (e.g. Shift-3 → a lower rank of Healing Wave). Options → Combat → "Mouseover Cast" on:
- [ ] Pointer over a party member or their frame, press the key: the heal lands on them, not on your target; with nothing under the pointer it goes to your target as before
- [ ] A harmful spell on such a key (e.g. Frost Shock): the pointer over an enemy hits that enemy; over a friendly unit it hits your target
- [ ] A Mouseover Cast modifier set (e.g. Shift, for a key bound to a plain key such as 3): only with the modifier held does the pointer pick the unit
- [ ] `/console ActionButtonUseKeyDown 0`, then `1` again: the key casts each time, once per press
- [ ] The key still shows the spell's icon, name and cooldown on the keyboard; `/keyui report` shows `mouseover=on routed=<number of such keys>`
- [ ] Mouseover Cast off: the key casts on your target again, `/keyui report` shows `mouseover=off routed=0`; the key binding window still lists the spell on that key
- [ ] Bind another spell to the key during a fight: the new spell casts with mouseover from the end of the fight on; no error, no "blocked" message
- [ ] Learn a new rank or a new spell bound before: it follows Mouseover Cast without a `/reload`
- [ ] With KeyUI disabled, the key still casts the spell on the target

#### Combat modes (issue #82)
- [ ] After updating: an install that had "Combat" ticked in the arrow menu shows "Stay open" in Options → When Combat Starts and in arrow menu → Combat; one that had not shows "Close". `/dump keyui_settings.stay_open_in_combat` prints nil
- [ ] "Close": KeyUI closes when combat starts and stays closed afterwards (as before)
- [ ] "Hide, then reopen": on a pull all KeyUI windows go, nothing is printed to chat; about 1.5 s after the fight they are back in place; page, modifiers, cooldowns and bindings changed during the fight are right; no `ADDON_ACTION_BLOCKED`
- [ ] Hide, then reopen, two pulls a second apart: KeyUI does not flash up in between
- [ ] Hide, then reopen with the mouse window closed by its Close button, the Controls window open on the controller tab and Shift ticked: after the fight keyboard and controller are back, the mouse is not, Controls is open on the same tab with Shift ticked
- [ ] Hide, then reopen, minimap button during the fight: "Will stay closed after combat.", and it does; clicking again says "Will reopen after combat.", and it does. `/keyui` during the fight: "Will reopen after combat." The minimap tooltip names the mode, and during the fight what will happen afterwards
- [ ] Hide, then reopen, die in the fight: KeyUI comes back about 1.5 s after the fight
- [ ] Hide, then reopen, combat during Edit Layout (a key dragged, another Shift+clicked away): after the fight the keys are as they were left and "Layout Edit Interrupted" asks. Until answered, hovering a key and pressing a movement key moves the character, and keys cannot be dragged. "Resume Editing" brings the Edit Layout dialog back; "Discard" restores the layout and opens Controls
- [ ] The same with the Save Layout name dialog open and a name half typed: "Resume Editing" brings the dialog back with that name. The same with "A keyboard layout named ... already exists. Replace it?" up: the popup goes at the pull, nothing is replaced, and "Resume Editing" brings the name dialog back
- [ ] With the question up, press ESC (or click the minimap button): KeyUI closes, no "Changes discarded."; opening it again shows the edit and the question
- [ ] Hidden for a fight, `/reload`: KeyUI is closed afterwards; `/keyui report` during a fight it is hidden for shows `suspended=combat`
- [ ] Full Reset puts the mode back to "Close"; importing a profile applies the mode it carries, and one exported by an older KeyUI with "Combat" ticked gives "Stay open"
- [ ] All three modes on Retail and on one Classic client; switching modes during a fight raises nothing

### In-Game Test Commands

```lua
/reload                  -- Reload UI to test addon load
/keyui                   -- Open KeyUI
-- Test: Open Keyboard/Mouse/Controller frames
-- Test: Verify keybinds display correctly
-- Test: Drag & drop spells onto action bars
-- Test: Click through tutorial
-- Test: Change settings and verify persistence
```

## Where the Code Lives

`KeyUI.toc` gives the load order; a file the TOC does not name never loads (the harness
checks that).

| File | What is in it |
|------|---------------|
| `Variables.lua` | Defaults, fonts, and the three tables everything else reads: `addon.SETTINGS` (kind, default, range or allowed values of every setting), `addon.DEVICES` / `addon.DEVICE_ORDER` (what differs between keyboard, mouse and controller by name) and `addon.internal` |
| `Validation.lua` | `NormalizeSettingTypes` (applies `addon.SETTINGS`), layout and profile validation, repair of saved layouts |
| `VersionCompat.lua`, `Mappings.lua`, `UIHelpers.lua` | `addon.VERSION`; key names and glyphs; buttons, tabs, glow, saving and placing device frames |
| `Layouts/*.lua` | The built-in layouts of each device, the order the layout menu lists them in and the names they go by there |
| `Frames/ActionButton.lua` | A key: `addon:CreateKeyButton(device, index)`, its secure attributes, charges, flash, procs, auto-cast |
| `Frames/Keyboard.lua`, `Mouse.lua`, `Controller.lua`, `Selection.lua` | The device frames, and reading the keys on screen as a layout |
| `Frames/Controls.lua` | The Controls window, built from parts (`build_size_row`, `build_option_checkboxes`, ...); its checkboxes are tables |
| `Frames/LayoutEdit.lua` | `addon:BeginLayoutEdit(device)`, the Edit Layout and name dialogs, the question about an edit a fight interrupted |
| `Frames/LayoutSelector.lua` | The layout menu (one builder for the three devices), deleting a custom layout |
| `Core.lua` | Libraries, `API_COMPAT`, `addon.compat`, the key pool, the minimap button, opening and closing, `addon:GetDeviceFrame(device)` |
| `Core/Combat.lua` | What is put off or refused in a fight, frame drags, hiding for a fight and coming back |
| `Core/FrameChrome.lua` | Click-through, backgrounds, ESC, the buttons on top, the arrow menu, key style and opacity, combat mode |
| `Core/DeviceLayout.lua` | `SetCurrentLayout`, `SelectLayout`, `UseLayoutByName`, `SaveDeviceLayout`, `DiscardLayoutChanges`, `IsEditingLayout` |
| `Core/Profile.lua` | Serialising, export and import of profiles and layouts, rename, copy, full reset, their popups |
| `Core/Bindings.lua` | From a binding to what a key shows: patterns, action slots, bar addons, pet bar, forms, spells, macros, Clique |
| `Core/Overlays.lua`, `Core/Keys.lua` | Cooldown, usable tint, count, range, Assisted Combat mark; tooltip, icon, key text and the refresh passes |
| `Core/Input.lua`, `Core/ContextMenu.lua` | Pressed keys, modifiers, edit-mode input, drags; the spellbook cache and the right-click menu |
| `Core/Events.lua`, `Core/Diagnostics.lua` | Pending updates and the event handler; performance overlay, `/keyui report`, slash commands |
| `MouseoverCast.lua`, `Settings.lua`, `Frames/Tutorial.lua` | Mouseover Cast bindings; the Options panel; the first-start hints |

Conventions that keep the three devices from growing apart again:

- A function that works on a device takes `device` (`"keyboard"`, `"mouse"`, `"controller"`)
  and looks names up in `addon.DEVICES[device]`. There is no `keyboard_*` / `mouse_*` /
  `controller_*` triplet of functions any more. The names 4.7 had
  (`select_keyboard_layout`, `discard_mouse_changes`, ...) exist only in
  `tools/harness/old_names.lua`, which `check.sh diff` loads so that the session of an
  older release still runs against the working tree.
- A pass over all keys goes through `addon:ForEachKey(fn, on_screen_only, ...)`.
  `SyncSecureAttributes` and the full reset keep their own loops on purpose.
- A new setting gets one entry in `addon.SETTINGS`; type repair, defaults and the reset
  follow from it.
- A local of one `Core` file that another needs goes through `addon.internal`: the owner
  sets `internal.<name>` at its end, a later file reads it at its top.

## Adding New Features

### Checklist for New Code

When adding new features, consider version compatibility:

1. **Check if the API exists in all versions**
   - Use `API_COMPAT` flags for API feature detection
   - Example: Only call `C_AssistedCombat` if `API_COMPAT.has_assisted_combat`

2. **Use centralized version detection**
   - Always use `addon.VERSION.USE_ATLAS` instead of calling `GetBuildInfo()` directly
   - Refer to `addon.VERSION.isModern` or `addon.VERSION.isClassic` for version checks (`isRetail` only for Retail game content)

3. **Provide fallbacks for Classic**
   - If using Blizzard templates, provide custom implementations
   - If using Atlas textures, bundle extracted BLP files in `Media/Atlas/`

4. **Test on all versions**
   - `tools/harness/check.sh` and `luacheck .` first; a new check goes into a scenario
   - Then the testing checklist above for what only the client can show

### Example: Adding a New UI Element

```lua
local USE_ATLAS = addon.VERSION.USE_ATLAS

local button
if USE_ATLAS then
    -- Retail: Use Blizzard template
    button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
else
    -- Classic: Create custom styled button
    button = addon:CreateStyledButton(parent, {
        width = 120,
        height = 30,
        label = "Click Me"
    })
end
```

## Packaging for Distribution

### Multi-Version TOC

The `KeyUI.toc` file supports multiple WoW versions via a single multi-value interface entry:

```
## Interface: 120107, 120105, 50504, 20506, 16001, 11509
```

This allows a **single addon package** to work on all WoW versions automatically.

Two Retail interface versions are listed on purpose. `120107` is the current target, but
`120105` clients are still in circulation, and a TOC that names only one of them gets flagged
as out of date on the other. Bartender4 and AdvancedInterfaceOptions do the same. The Classic
values were cross-checked against ElvUI, Dominos, Bartender4 and AdvancedInterfaceOptions,
which all declare `50504`, `20506` and `11509`.

### Building with BigWigsMods/packager

The packager automatically detects multi-version TOCs and creates a single package:

```bash
# Install packager
curl -s https://raw.githubusercontent.com/BigWigsMods/packager/master/release.sh | bash

# Package will be uploaded to CurseForge/Wago with multi-version support
```

Users downloading from CurseForge/Wago will automatically receive the correct version for their client.

## Version History

### All-in-One Strategy (Current)

- Single codebase supports all WoW versions
- Runtime version detection via `addon.VERSION`
- API compatibility layer via `API_COMPAT`
- Custom fallback implementations for Classic
- Total size: about 25 MB, nearly all of it `Media/` (24.7 MB, 15.0 MB of that in the atlas
  files above); the Lua code is under 1 MB

### Why All-in-One?

1. **Maintainability**: Bug fixes apply to all versions instantly
2. **No code duplication**: DRY principle maintained
3. **Simplified testing**: One codebase to test across clients
4. **Feature parity**: All versions get same features
5. **User convenience**: Works everywhere without version checking
6. **Small team reality**: 1-2 developers can maintain efficiently

## Troubleshooting

### Common Issues

**"attempt to index field 'VERSION' (a nil value)"**
- Cause: `VersionCompat.lua` not loaded before other files
- Fix: Ensure `VersionCompat.lua` is listed in TOC before `UIHelpers.lua`

**Textures not loading on Classic**
- Cause: Missing BLP files in `Media/Atlas/`
- Fix: Ensure all ten texture files are committed to git and included in package

**Lua error on Retail with "SetTexture"**
- Cause: Wrong texture path (Classic path used on Retail)
- Fix: Check `USE_ATLAS` conditional is correct

**Tab buttons look wrong**
- Cause: Wrong button template or custom implementation
- Fix: Verify `USE_ATLAS` check and correct template/fallback used

## Further Reading

- [TOC Format - Warcraft Wiki](https://warcraft.wiki.gg/wiki/TOC_format)
- [Multi-TOC Support - CurseForge](https://support.curseforge.com/support/solutions/articles/9000209856)
- [BigWigsMods Packager - GitHub](https://github.com/BigWigsMods/packager)
- [WoW API Changes by Version - Warcraft Wiki](https://warcraft.wiki.gg/wiki/Patch)

---

**Maintained by:** KeyUI Development Team
**Last Updated:** 2026-12-31
**Supported Versions:** Retail 12.1.7 + 12.1.5, Forever 1.60.1, MoP 5.5.4, Anniversary 2.5.6, Classic Era 1.15.9
