# doorsopenbaltimore

A frozen, unofficial demo of a 2025 pilot app for visiting the buildings that
open their doors during Doors Open Baltimore.

**To run it, open `demo/index.html` in a browser.** There is nothing to install,
build or sign in to.

This project is finished as it stands. It is not affiliated with the event's
organizers, and the doors, hours and links are as the pilot knew them in
September 2025.

## What the demo does

- Lists 46 doors by distance, with a compass arrow, hours, search and an
  open-now filter. The clock at the top sets the time on event day.
- Lets you play an explorer, a volunteer or an admin (gear icon).
- Everyone else is made up: the volunteer who checks you in, the explorers who
  wait for you, the people in the chat and the counts in the logs.
- Keeps what you enter in your own browser. It sends nothing to a server. The
  ABOUT and NAVIGATE TO buttons open other websites.

## What is in here

| Folder | Contents |
| --- | --- |
| `demo/` | The demo: one page, one style sheet, one script and one data file |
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

## License

CC0 1.0 Universal: this work is dedicated to the public domain.
See [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).

## Legal / Copyright

Knowledge lives in relationship, not ownership.
