# Building offline maps

Needs bash, curl and Python 3. Nothing to install.

```bash
tools/map/fetch.sh story-county
```

```bash
python3 tools/map/build.py story-county
```

This writes `tools/map/out/story-county.diamap`. Send it to an iPhone by AirDrop or Files, and open it with Decentral IA.

**Your own county:** add it to `regions.json`. `bounds` are west, south, east, north. `center` is the middle of the main town, as longitude, latitude. Keep it to about one county, so the download and the file stay small.

With no name, both commands work on the Des Moines map that ships in the app, and write to `ios/App/Resources/Map`.

Downloads are kept in `build/`. Delete a region's files there to get fresh data. The map data is © OpenStreetMap contributors, under the Open Database License. Keep that credit if you pass a map on.

## What's in a `.diamap` file

A SQLite database in the [MBTiles](https://github.com/mapbox/mbtiles-spec) layout, with vector tiles for zoom 8 to 14, plus:

- `metadata` also has `dia_version` (`1`), `dia_id`, and `dia_date` (when the data was current).
- `files(name, data)` holds `streets.json` and `useful.json`, each compressed with zlib.

Apps must treat the file as untrusted, copy what passes into a new file, and never use the original. Refuse the whole file, and keep any earlier copy, unless all of this holds:

- The file is at most 200 MB, and `metadata`, `tiles` and `files` are tables, not views. Ignore anything else in it. Turn off `trusted_schema` first.
- `dia_version` is `1`. `dia_id` is 1 to 40 lowercase letters, digits or hyphens, doesn't start with a hyphen, and isn't `desmoines`.
- `name` is one line of 1 to 60 characters, `dia_date` is under 40, and `format` is `pbf`.
- `bounds` are four real numbers in order, at most 3 degrees each way, and `center` is inside them.
- There are 1 to 60,000 tiles, each at zoom 8 to 14 with a row and column that exist at that zoom. Each is a blob of at most 1 MB: plain gzip with no optional header fields, opening to at most 8 MB.
- `streets.json` and `useful.json` are each under 40 MB, packed and opened. Stop unpacking at the limit. Every corner and place is within 0.1 degrees of the bounds, with at most 5,000 places.

A corner found only on a map that isn't home goes to review. It never becomes a pin by itself.

[cases.json](cases.json) has files to test against: copy `story-county.diamap`, run each case's `sql` on the copy, then try to add it. The cases are Apache 2.0, like the [message format](../../docs/message-format/LICENSE). The map is © OpenStreetMap contributors, under the Open Database License.
