# half-plate

A local, searchable corpus of historical photographs from the Alexander Turnbull Library, and a way to download chosen ones at high resolution.

Named for the half-plate negatives (4¾ × 6½ inches) that make up much of the collection.

## Set up

```sh
bundle install
export DIGITALNZ_API_KEY=...   # optional: raises the shared rate limit
```

Parallax scenes also need [uv](https://docs.astral.sh/uv/), which installs the Python side by itself. The first run downloads about 300 MB of models, plus PyTorch.

The site needs Node 22 or later: `npm --prefix site install`.

## Use

```sh
bin/half-plate crawl --pages 20                  # a random sample
bin/half-plate stats
bin/half-plate search --text "Lambton Quay" --to 1940

bin/half-plate list streets --text street --from 1900 --to 1940
bin/half-plate download streets --limit 20       # 20 at random, 2,048px wide
bin/half-plate parallax streets                  # then open data/scenes/index.html
```

**Crawl.** By default this takes every dated Turnbull image that has been digitised, whatever its usage rights, except aerials and works of art (which are mostly political cartoons). That is about 250,000 records to read and roughly 2,600 requests, so allow a few hours, and about 1 GB of disk. Stop whenever you like: the same command carries on. Add `--free-only`, `--with-aerials`, `--with-art` or `--text "Rimutaka Incline"` to change what is read; each combination is its own crawl. `--restart` reads everything again.

**Download.** Picks at random from the list, passing over what you already have. `--in-order` goes by date instead. `--width max` asks for full size. Items with several images give only the first unless you pass `--all-pages`.

**Parallax.** Makes a scene for each downloaded photograph in the list. `--redo` makes them again.

To make a scene from any photograph: `uv run parallax/build.py photo.jpg out_folder`

## How it works

1. **Crawl.** DigitalNZ stops paging at 10,000 results without a key, so a search is cut into ranges of years. Pages are read in random order, so a partial crawl is a fair sample. About 17,000 records have no date and cannot be reached this way.
2. **Store.** `data/corpus.sqlite3` keeps every record whole in `records.raw`; the other columns are copies for searching. "Digitised" means having an `ndha:` identifier. Anything left out keeps only its id and the reason, in `skipped`.
3. **List.** A list is a saved search, not a fixed set, so it grows as the corpus does.
4. **Download.** The `ndha:IE…` identifier leads to a IIIF manifest, which gives the image address and full size. The `images` table records where each file came from.
5. **Parallax.** Depth Anything V2 Small estimates depth, LaMa fills in what is hidden behind foreground edges, and `movement` in `build.py` works out how far the viewpoint can shift before too much of the picture is invented. Each scene is one HTML file that opens without a server, with a button that shows the invented areas. `scenes.score` ranks how much parallax there is: aerials and flat views score near zero, foliage scores high.

Known weak spots: faint halos around dark figures against a pale sky, and plate edges or mounts that `trim` misses, which get read as something close to the camera.

## The site

A static [Astro](https://astro.build/) site in `site/`: the photograph fills the page, moving in a slow orbit, with every other one a tile away.

```sh
npm --prefix site run dev       # http://localhost:4321
npm --prefix site run build     # to site/dist
```

`site/src/gallery.json` names the groups and the photographs in each, in the order they play. Each one needs a scene in `data/scenes/`; running or building the site copies those scenes to `site/public/scenes/`, which is not committed. The site therefore builds only where the scenes are.

It is not published. Pages ask search engines not to index them, and the rights below need settling first.

## Being a good guest

- One request at a time, a second apart, with a user agent that says who is asking.
- One restricted item is noted and passed over. Three refusals in a row, or being asked to slow down, stops the run. Leave it a while rather than working around it.
- The library's own viewer offers 1,080px downloads as well as the manifest. Before downloading thousands of images, ask: ATL@dia.govt.nz.
- Rights are stored from both DigitalNZ (`records.rights`, `records.usage`) and the library (`manifests.rights`), and the two can disagree. Most of this collection has not had its copyright assessed. For those, the library allows private study, asks for permission before images are shared, and asks that they are not recoloured or overprinted. A parallax scene alters the image, so check before publishing one.

## Tests

```sh
bundle exec rake
```
