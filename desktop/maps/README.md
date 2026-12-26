# Iowa map files

Download the raw .diamap files, then choose **Maps → Add or replace a .diamap file**. These files work offline. The built-in Des Moines map stays installed.

| File | Area | Data date |
| --- | --- | --- |
| [story-county.diamap](story-county.diamap) | Ames and Story County | 2026-12-25 |
| [linn-county.diamap](linn-county.diamap) | Cedar Rapids and Linn County | 2026-12-23 |

Both are derived from [© OpenStreetMap contributors](https://www.openstreetmap.org/copyright) and distributed under [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/). Keep this credit when passing them on. The Story file is the iPhone test package from commit 374df26d. The Linn preview uses [Geofabrik's Iowa extract](https://download.geofabrik.de/north-america/us/iowa.html), filtered to nodes and ways inside or touching the region and processed by the same [map builder](https://github.com/jayfruechte/decentral-ia/tree/374df26d/tools/map). Complex features mapped as relations may be missing. These are reference maps. Check conditions independently.

Choose **Show on map** to visit a county without changing home. **Set home** changes how new intersections are resolved. For example, Lincoln Way & Grand Avenue goes to review when only found outside home. With Story County as home, the Ames crossing can resolve directly. When several distant crossings match, only a single match within 10 km of the home center can be chosen automatically. A change to home never moves an existing report.

A map ID identifies a local copy. Importing the same ID replaces that copy after validation. Removing the home map restores Des Moines as home. Removing map data leaves reports and private drawings in place. Map changes persist in the current workspace, except in temporary drill modes. Import files only from trusted sources.
