# half-plate

A local, searchable corpus of historical photographs from the Alexander Turnbull Library, and a way to download chosen ones at high resolution.

Named for the half-plate negatives (4¾ × 6½ inches) that make up much of the collection.

## Set up

```sh
bundle install
export DIGITALNZ_API_KEY=...   # optional: raises the shared rate limit
```

Parallax scenes also need [uv](https://docs.astral.sh/uv/), which installs Python and its packages for you. The first run downloads about 2 GB of models, plus PyTorch.

The site needs Node 22.13 or later: `npm --prefix site install`.

## Use

```sh
bin/half-plate crawl --pages 20                  # a random sample
bin/half-plate stats
bin/half-plate search --text "Lambton Quay" --to 1940

bin/half-plate list streets --text street --from 1900 --to 1940
bin/half-plate download streets --limit 20       # 20 at random, 2,048px wide
bin/half-plate parallax streets                  # then see them on the site, below
```

**Crawl.** By default this takes every dated Turnbull image that has been digitised, except aerials and works of art (which are mostly political cartoons). That is about 250,000 records to read and roughly 2,600 requests, so allow a few hours, and about 1 GB of disk. You can stop whenever you like; run the same command to carry on. Add `--free-only`, `--with-aerials`, `--with-art` or `--text "Rimutaka Incline"` to change what is read; each combination is its own crawl. `--restart` reads everything again.

**Download.** Picks at random from the list, passing over what you already have. `--in-order` goes by date instead. `--width max` asks for full size. Items with several images give only the first unless you pass `--all-pages`.

**Parallax.** Makes a scene for each downloaded photograph in the list. `--redo` makes them again.

To make a scene from any photograph: `uv run parallax/build.py photo.jpg out_folder`

## How it works

1. **Crawl.** DigitalNZ stops paging at 10,000 results without a key, so a search is cut into ranges of years. Pages are read in random order, so a partial crawl is a fair sample. About 17,000 records have no date and cannot be reached this way.
2. **Store.** `data/corpus.sqlite3` keeps every record whole in `records.raw`; the other columns are copies for searching. "Digitised" means having an `ndha:` identifier. Anything left out keeps only its id and the reason, in `skipped`.
3. **List.** A list is a saved search, so it grows as the corpus does.
4. **Download.** The `ndha:IE…` identifier leads to a IIIF manifest, which gives the image address and full size. The `images` table records where each file came from.
5. **Parallax.** Apple's Depth Pro estimates how far away everything is, and LaMa fills in the areas hidden behind things in the foreground. `movement` in `build.py` then limits how far the viewpoint can shift, so that not too much of the picture is made up. Each scene is a folder of images and a `scene.json` in `data/scenes/`, which the site draws. `scenes.score` records how much parallax a scene has. Aerials and flat views score near zero, and foliage scores high.

Two things still go wrong. Dark figures against a pale sky can get faint halos, and any plate edge or mount that `trim` misses is read as something close to the camera.

## The site

`site/` holds a static [Astro](https://astro.build/) site. Each photograph fills the page and moves slowly in a small loop. A button opens thumbnails of the rest.

```sh
npm --prefix site run dev       # http://localhost:4321
npm --prefix site run build     # to site/dist
```

Running or building the site copies every finished scene in `data/scenes/` to `site/public/scenes/`, which is not committed. It also writes `site/src/gallery.json` (not committed either), which names the groups and the photographs in each, in the order they play. Groups come from words in each record's title and description; the words are listed in `site/scripts/sync.mjs`. To leave a photograph out, add its record id to `site/src/skip.json`. You can only build the site on a machine that has the scenes.

The pages ask search engines not to list them.

## Deploy

The site runs on a home server, in a [Caddy](https://caddyserver.com/) container behind a Cloudflare tunnel. The server needs SSH access, `rsync` and Docker Compose 2.23.1 or later.

```sh
DEPLOY_HOST=myserver bin/deploy
```

This builds the site on this machine, sends the changed files to `$HOME/$SITE_NAME` on the server and starts a container with the same name. `SITE_NAME` is `nz-archival-photos` unless you set it. The container also joins the network that `cloudflared` is on: set `CLOUDFLARE_NETWORK` if that is not `cloudflare_default`. The Caddy config is inside `deploy/compose.yml`. The container runs without root, on a read-only filesystem with no published ports.

Two things are set up by hand, once, in Cloudflare:

1. Point a tunnel hostname at `http://nz-archival-photos:8080`.
2. Add a Cloudflare cache rule that makes that hostname eligible for cache and follows the server's cache headers.

A scene that is built again can show its old pictures for up to a day. Purge the Cloudflare cache to see it sooner.

## Request limits

- One request at a time, a second apart, with a user agent that says who is asking.
- One refused item is noted and passed over. Three refusals in a row, or being asked to slow down, stops the run. If that happens, wait a while before you try again. Don't work around it.

## Tests

```sh
bundle exec rake
```
