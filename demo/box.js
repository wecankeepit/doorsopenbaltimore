// The shared prompt box at the foot of the demo. build.mjs puts in the address of its function.
import { startSite } from './wikiware/site.js';
import { BLOOMWINNOW } from './wikiware/account.js';

startSite({
  name: 'doorsopenbaltimore',
  server: '@SERVER@',
  gateway: BLOOMWINNOW,
  tab: BLOOMWINNOW.tab,
  story: '/story.json',
  apart: true,   // the function is in another Firebase project than the page
  code: 'https://github.com/wecankeepit/doorsopenbaltimore',
  room: 'site',
  answers: 'page',
  protect: ['#strip', '#tabs'],
  suggestions: ['What was Doors Open Baltimore?', 'How did check-in work in the pilot app?', 'Make the page quieter: smaller letters, no capitals'],
});
