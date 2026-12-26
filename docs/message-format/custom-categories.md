# Custom categories (proposed)

A neighborhood or group can name its own categories, such as `#GARDEN` or `#POTLUCK`, and give each a name, icon and color. Licensed under Apache 2.0.

## On the radio
Nothing new. A report still reads `#GARDEN 41.60000,-93.62500 | hose is broken`. An app that has never heard of the category shows `#GARDEN` with a generic marker.

**Defining a category doesn't change which messages are reports.** That would make the same message a report on one device and chat on another. So the [rule for unknown tags](README.md) still applies: a hand-typed `#GARDEN hose is broken` stays chat, because it has no clear place and no ` | `. Software always sends the ` | `, or a place.

## A category
| Part | Rule |
|---|---|
| Tag | A letter, then 1 to 11 letters or digits, A to Z only. Any case; stored in capitals. |
| Name | 1 to 40 bytes of UTF-8. No `\|`, `;`, control or format characters (Unicode Cc, Cf, Zl, Zp), or spaces other than the plain one. It can't start or end with a space. |
| Icon | One of the names in the list |
| Color | One of the names in the list |

These tags are taken: the built-in ones, their other spellings, and words with another meaning. The full list, the icons and the colors are in [custom-categories.json](custom-categories.json). No icon or color looks like a distress message.

A device keeps at most 12.

## Sharing code
Shown as a QR code or copied as text. **It is never sent by radio.**

    DIC1:GARDEN|garden|green|Community garden;POTLUCK|food|orange|Potluck

After `DIC1:` come 1 to 12 categories separated by `;`, each `tag|icon|color|name`. Ignore space around the whole code. An icon or color that isn't in the list becomes `pin` or `gray`, so the lists can grow. Anything else wrong rejects the whole code.

The code isn't signed. It says nothing about who made it.

## What an app does
- **Importing:** show what's in the code first. A tag that is already defined differently keeps the owner's version unless they choose to replace it.
- **Showing:** show the tag with the name in a report's details and before importing, so a name like "Fire" can't pass for the built-in category.
- **Reports already received** take on the name, icon and color. Their text never changes.
- **Filters and time on the map** work for each custom category. Without its own time, it uses the time for all reports, not the one for other tags.
- **Deleting** a category deletes no reports. They go back to `#TAG` with the generic marker, and that tag's filter and time settings are cleared, so adding it again can't silently hide reports.

Every implementation should pass the codes in [custom-categories.json](custom-categories.json). `"categories": null` means reject.
