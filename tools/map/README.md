# Building offline maps

**The easy way:** the [map maker](https://jayfruechte.github.io/decentral-ia/maps/) makes a map of anywhere in the world in your browser. Pick a box, download the `.diamap`, and open it in either app. Its code is in [site/](../../site/README.md).

**The scripts** do the same from a terminal. Needs bash, curl and Python 3. Nothing to install.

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

### Known antennas (optional)

`files` may also hold `antennas.json`, compressed the same way. It lists radios that a public node map showed inside the box when the file was made:

    {"source": "meshmap.net", "date": "2026-12-29T14:00:00Z", "antennas": [
      {"id": 3735928559, "name": "Example relay", "short": "RLY", "lat": 42.03, "lon": -93.62,
       "within": 1459.5, "relay": true, "heard": 1798552800}]}

- `source` is one line of 1 to 60 characters. `date` is under 40 characters.
- `id` is the radio's number, 1 to 4294967295. `name` is up to 40 characters and `short` up to 4. Both can be empty.
- `within` is how many meters off the location could be, above 0. Leave it out when that isn't known; never guess.
- `relay` is true for a radio set up to pass messages along. `heard` is when it was last heard, in Unix seconds. Both are optional.
- At most 5,000, each within 0.1 degrees of the bounds. Refuse the whole file if any entry breaks these rules. Older versions of the apps ignore this file.

Show them apart from radios on the person's own mesh, with the source and date, and never as live. They aren't reports, they don't change where a `HERE` report goes, and being listed doesn't mean a radio is on, in range or on the same channel. When the person's own radio knows the same `id`, show only what that radio says.

Whoever makes the file leaves out trackers and hidden radios, because those follow a person. Never commit a real list to this repository.

A corner found only on a map that isn't home goes to review. It never becomes a pin by itself.

[cases.json](cases.json) has files to test against: copy `story-county.diamap`, run each case's `sql` on the copy, then try to add it. The cases are Apache 2.0, like the [message format](../../docs/message-format/LICENSE). The map is © OpenStreetMap contributors, under the Open Database License.
