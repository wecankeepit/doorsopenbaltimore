/** Settings of the shared prompt box. What differs per host is in ../site.json, which build.mjs copies here. */
const site = require('./site.json');

module.exports = {
  site: { address: site.address, label: new URL(site.address).host, origins: [site.address], back: '/', apart: true },
  marks: { ip: 'doorsopenbaltimore-ip', work: 'doorsopenbaltimore', seal: 'doorsopenbaltimore-seal' },
  secrets: ['OPENROUTER_SEAL'],
  limits: site.limits,
  ...(site.gateway ? { gateway: site.gateway } : {}),
  copilot: { clientId: '' },
  web: { agent: 'doorsopenbaltimore-demo/1.0 (https://wecankeepit.org)' },
  box: {
    // The sealing words are in functions/.env, not in Secret Manager.
    secrets: [],
    ...(site.database ? { database: site.database } : {}),
    ...(site.report ? { report: site.report } : {}),
    source: { repo: 'wecankeepit/doorsopenbaltimore', files: /^(README\.md|demo\/\w+\.(js|css|html)|pilot-2025\/(firestore\.rules|functions\/index\.js|lib\/[\w./-]+\.dart))$/ },
    about: `The site is a frozen, unofficial demo of a 2025 pilot app for Doors Open Baltimore, a day on which buildings around the city open to visitors. It is not affiliated \
with the event's organizers. The event of October 25, 2025 is over, and the doors, hours and links are as the pilot knew them in September 2025. Everyone else in the demo is made \
up, and what a visitor enters stays in their own browser. The pilot was an Android and iOS app with live check-in between phones, a real group chat and sign-in; its code is kept \
for reference. The code is at github.com/wecankeepit/doorsopenbaltimore. Contact: ionoff.com@proton.me.

Parts of the page: the black strip at the top, whose clock sets the time on event day; DOORS, the 46 buildings by distance with a compass arrow, hours, a filter and OPEN NOW, each \
with I'M HERE!, ABOUT and NAVIGATE TO; OPENED, where a volunteer checks you in and you give stars, or, as a volunteer, where you check explorers in; BALT, the group chat; LOGS, \
the counts, which only an admin sees; and the gear, which sets name, role (explorer, volunteer or admin) and color. You can't press these for the visitor; say where they are.`,
    look: 'Colors are variables on :root: --mine (the visitor\'s own color, set by the page) and --bg, a pale tint of it. A door is .card with its name in h2; the clock strip is #strip, the bottom bar nav#tabs, a chat message .msg p. Letters are bold capitals, edges square and 2px black.',
  },
};
