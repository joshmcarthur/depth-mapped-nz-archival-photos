// Copies every finished scene from the pipeline's data folder into the site, and writes src/gallery.json
// to match, grouped by words in each record. Ids listed in src/skip.json are left out.
import { cpSync, existsSync, mkdirSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { DatabaseSync } from 'node:sqlite';
import { fileURLToPath } from 'node:url';

const here = path => fileURLToPath(new URL(path, import.meta.url));
const FILES = ['scene.json', 'photo.jpg', 'depth.png', 'back.jpg', 'backdepth.png', 'thumb.jpg'];

// A photograph goes in the first group with a word in its title or description, so the order matters.
const GROUPS = [
  ['War and military', 'soldiers?|war|army|regiment|military|troops|camp|navy|naval|officers?|battalion|mounted rifles'],
  ['Ships and harbours', 'ships?|barque|steamers?|schooner|vessels?|wharf|wharves|harbours?|ports?|launch|yachts?|boats?|ferry|beach|bay|coast'],
  ['Railways and transport', 'railway|trains?|locomotives?|station|trams?|cars?|trucks?|bus(?:es)?|aeroplanes?|aircraft|coach|wagons?|bicycles?|motor\\w*'],
  ['Sport and recreation', 'sports?|team|club|rugby|football|cricket|golf\\w*|tennis|bowl\\w*|hockey|netball|races?|racing|horses?|rowing|athletes?|swim\\w*|hunt\\w*|shooting|fishing|picnic'],
  ['Weddings and gatherings', 'wedding|bride\\w*|crowds?|gathering|parade|meeting|ceremony|opening|celebrations?|dinner|dance|party|concert|exhibition|show|conference|reception|unveiling|visit|group'],
  ['Buildings and interiors', 'building|house|homestead|home|church|cathedral|school|college|hotel|hall|interior|room|offices?|library|hospital|museum'],
  ['Work and industry', 'factory|works?|workers?|working|mill|farm\\w*|milk\\w*|dairy|logging|sawmill|timber|shop|store|mines?|mining|gold|sheep|cattle|shear\\w*|construction|company|ltd'],
  ['Streets and towns', 'streets?|roads?|town|city|borough|bridge|square|corner|looking'],
  ['Bush and landscape', 'bush|forest|rivers?|mountains?|mount|lake|trees?|falls|valley|hills?|glacier|island|gardens?|park|views?|scene'],
  ['People and portraits', 'portraits?|man|men|woman|women|child\\w*|boys?|girls?|baby|family|mr|mrs|miss|sir|lady|unidentified|members?'],
].map(([name, words]) => ({ name, match: new RegExp(`\\b(?:${words})\\b`, 'i'), photos: [] }));
const other = { name: 'Other', photos: [] };

const skip = new Set(JSON.parse(readFileSync(here('../src/skip.json'))));
// A folder without all its files is a scene still being made, or one that was interrupted.
const ids = readdirSync(here('../../data/scenes'))
  .filter(name => /^\d+$/.test(name) && FILES.every(file => existsSync(here(`../../data/scenes/${name}/${file}`))))
  .map(Number)
  .filter(id => !skip.has(id))
  .sort((a, b) => a - b);
if (!ids.length) {
  console.error('No finished scenes in data/scenes');
  process.exit(1);
}

const db = new DatabaseSync(here('../../data/corpus.sqlite3'), { readOnly: true });
const record = db.prepare("SELECT title, json_extract(raw, '$.description') AS description FROM records WHERE id = ?");
for (const id of ids) {
  const { title, description } = record.get(id) ?? {};
  const text = `${title ?? ''} ${description ?? ''}`;
  (GROUPS.find(group => group.match.test(text)) ?? other).photos.push(id);
}
db.close();

const groups = [...GROUPS, other].filter(group => group.photos.length).map(({ name, photos }) => ({ name, photos }));
writeFileSync(here('../src/gallery.json'), `${JSON.stringify(groups, null, 2)}\n`);

rmSync(here('../public/scenes'), { recursive: true, force: true });
for (const id of ids) {
  mkdirSync(here(`../public/scenes/${id}`), { recursive: true });
  for (const file of FILES) cpSync(here(`../../data/scenes/${id}/${file}`), here(`../public/scenes/${id}/${file}`));
}
console.log(`Copied ${ids.length} scenes: ${groups.map(group => `${group.name} ${group.photos.length}`).join(', ')}`);
