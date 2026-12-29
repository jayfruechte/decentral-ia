# Website and map maker

The site at [jayfruechte.github.io/decentral-ia](https://jayfruechte.github.io/decentral-ia/). The [map maker](https://jayfruechte.github.io/decentral-ia/maps/) turns any box on the world map into a `.diamap` file for both apps. There's no server of ours: the browser asks public OpenStreetMap servers and builds the file itself.

    npm ci
    npm run dev
    npm test

- `src/build.js` follows the same steps as [tools/map/build.py](../tools/map/build.py), and a test compares the two on a made-up town. Change both together. It also fills in the sea from coastlines, which the Python version doesn't.
- `src/nodes.js` reads the public list of Meshtastic radios from [meshmap.net](https://meshmap.net) for the optional known antennas. It leaves out trackers, TAK and hidden radios. The list is fetched by each visitor's browser and is never saved in this repository.
- The file format is in [tools/map/README.md](../tools/map/README.md).

## Publishing

For now the built site is copied by hand into the `decentral-ia` folder of [jayfruechte.github.io](https://github.com/jayfruechte/jayfruechte.github.io), which gives the same address: run `npm run build`, replace that folder with `dist/`, and push.

To publish from here instead, choose **GitHub Actions** under Settings, Pages, and add the repository variable `PUBLISH_SITE` with the value `yes`. Every push to `main` then publishes, and the copied folder can go.
