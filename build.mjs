// Builds dist/: the demo, and the prompt box when site.json names a function for it.
//   node build.mjs
import { execFileSync } from 'node:child_process';
import { copyFileSync, cpSync, readFileSync, rmSync, writeFileSync } from 'node:fs';

process.chdir(import.meta.dirname);
const site = JSON.parse(readFileSync('site.json', 'utf8'));
const once = (text, old, by) => {
  if (text.split(old).length !== 2) throw new Error(`not there once: ${old}`);
  return text.replace(old, () => by);
};

rmSync('dist', { recursive: true, force: true });
cpSync('demo', 'dist', { recursive: true, filter: (file) => !/\.d\.ts$/.test(file) });
if (site.server) {
  writeFileSync('dist/index.html', once(readFileSync('dist/index.html', 'utf8'), '<script src="sites.js">', '<script type="module" src="box.js"></script>\n<script src="sites.js">'));
  writeFileSync('dist/box.js', once(readFileSync('dist/box.js', 'utf8'), '@SERVER@', site.server));
  // How the app came to be, for the question marks beside its parts.
  execFileSync('node', ['functions/wikiware/story.js', 'annotations.json', 'story.parts.json', 'dist/story.json'], { stdio: 'inherit' });
} else {
  rmSync('dist/box.js');
  rmSync('dist/wikiware', { recursive: true });
}
copyFileSync('site.json', 'functions/site.json');
console.log('dist is ready');
