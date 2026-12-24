// Copies the scenes listed in src/gallery.json from the pipeline's data folder into the site.
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync } from 'node:fs';
import { fileURLToPath } from 'node:url';

const here = path => fileURLToPath(new URL(path, import.meta.url));
const FILES = ['scene.json', 'photo.jpg', 'depth.png', 'back.jpg', 'backdepth.png', 'thumb.jpg'];
const ids = JSON.parse(readFileSync(here('../src/gallery.json'))).flatMap(group => group.photos);

const missing = ids.flatMap(id => FILES.map(file => `../data/scenes/${id}/${file}`).filter(path => !existsSync(here(`../${path}`))));
if (missing.length) {
  console.error(`Missing scene files:\n${missing.join('\n')}`);
  process.exit(1);
}

rmSync(here('../public/scenes'), { recursive: true, force: true });
for (const id of ids) {
  mkdirSync(here(`../public/scenes/${id}`), { recursive: true });
  for (const file of FILES) cpSync(here(`../../data/scenes/${id}/${file}`), here(`../public/scenes/${id}/${file}`));
}
console.log(`Copied ${ids.length} scenes`);
