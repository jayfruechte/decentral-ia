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

Apps must treat the file as untrusted. The iPhone app copies checked contents into a new file, and never uses the original.
