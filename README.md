# doorsopenbaltimore

A frozen, unofficial demo of a 2025 pilot app for visiting the buildings that
open their doors during Doors Open Baltimore.

**To run it, open `demo/index.html` in a browser.** There is nothing to install,
build or sign in to. The prompt box at the foot of the page is the one part that
needs more: see "Your own site" below.

This project is finished as it stands. It is not affiliated with the event's
organizers, and the doors, hours and links are as the pilot knew them in
September 2025.

## What the demo does

- Lists 46 doors by distance, with a compass arrow, hours, search and an
  open-now filter. The clock at the top sets the time on event day.
- Lets you play an explorer, a volunteer or an admin (gear icon).
- Everyone else is made up: the volunteer who checks you in, the explorers who
  wait for you, the people in the chat and the counts in the logs.
- Keeps what you enter in your own browser. The ABOUT and NAVIGATE TO buttons
  open other websites.
- On a site with the prompt box, what you type in that box goes to a server and
  to AI models. The site also records how its pages are used: what was on the
  screen, clicks and scrolling, for 90 days, and then only sums such as visits a
  day. Your name in the demo, the doors you visit, your location and your chat
  messages are left out of both.
- wecankeepit's own copy also uses Google Analytics. A copy you run doesn't.

## What is in here

| Folder | Contents |
| --- | --- |
| `demo/` | The demo: one page, one style sheet, one script and one data file |
| `functions/` | The server part of the prompt box |
| `annotations.json`, `story.parts.json` | How the app came to be, shown behind small question marks, and where each mark stands |
| `build.mjs`, `site.json`, `firebase.json` | For your own site: they build `dist/` and put it online |
| `pilot-2025/` | The pilot's own code: Flutter screens, server functions and database rules |

The pilot was an Android and iOS app with live check-in between phones, a real
group chat, sign-in and welcome texts. Its code is kept for reference. It does
not run as is, because the Android and iOS project folders were left out.

## Picking it up again

- **Another year or city:** change `demo/sites.js`. The date at the top of the
  page is in `demo/index.html`, and the title and heading are in `index.html`
  and `app.js`.
- **Live check-in:** the made-up people come from `explorerScreen`,
  `volunteerScreen` and `chatScreen` in `demo/app.js`. Replace their timers with
  reads and writes to a shared database. `pilot-2025/firestore.rules` shows how
  the pilot protected its own.

## Your own site

1. In `site.json`, put your site's address and the address its function will have
   (`https://us-central1-your-project.cloudfunctions.net/doorsOpenBox`). In
   `firebase.json`, put your project's name for `YOUR_PROJECT`.
2. Put `OPENROUTER_SEAL=` and 64 random hexadecimal characters in
   `functions/.env`. They lock a visitor's own OpenRouter key.
3. `node build.mjs`, then `npm --prefix functions install`, then
   `firebase deploy`.

Without a server in `site.json`, `node build.mjs` makes the demo alone. The box
works with a visitor's own OpenRouter account, and with free AI if your own
bloomwinnow is named under `gateway`.

## License

CC0 1.0 Universal: this work is dedicated to the public domain.
See [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).

## Legal / Copyright

Knowledge lives in relationship, not ownership.
