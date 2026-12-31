<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/logo/today-horizontal-dark.svg">
  <img src="assets/logo/today-horizontal-light.svg" alt="Today" width="260">
</picture>

# Today, an ADHD dashboard

A simple, easy-to-use task planner focused on the needs of people with symptoms of ADHD. It's built around one rule: when you open it, you should know what to do next within five seconds.

![The desktop layout: today on the left, weekly limits and what is coming up on the right](screenshots/desktop.png)

| Today | Adding a task | Focus | Dark mode |
|---|---|---|---|
| ![Today's tasks, three at most](screenshots/today.png) | ![Adding a task with a day and time](screenshots/add.png) | ![One task with a focus timer](screenshots/focus.png) | ![The focus screen in dark mode](screenshots/focus-dark.png) |

## The idea

Most to-do apps get harder to open the longer you ignore them. This one is designed for ADHD, so it avoids that:

- **Three tasks in view at most.** Finish one and the next one set for today takes its place. Everything else waits out of sight.
- **One task at a time.** Opening a task fills the screen with it, its first tiny step and a focus timer.
- **No guilt.** No red overdue piles, and streaks by life area survive a day off. Missed tasks quietly move back to Later.
- **Adding a task takes only a title.** Days, repeats and time goals are optional.

The logo is a small first step in front of a big climb. The step carries the color, because that's the part to do now.

## Features

- Weekly spending limits: your own count or dollar limits, starting fresh every Monday
- Focus timers you can pause, with break prompts, plus time goals that fill as you focus
- Extra time counts when you keep going past the timer, with an easy fix if you forgot to stop it
- "I'm stuck" help: do just two minutes, make the task smaller, or swap it
- Days, times and repeating tasks that never pile up
- Brain dump for catching stray thoughts, sorted later
- One-tap Done with Undo
- Light and dark modes, phone and desktop layouts, reduced-motion support
- Edits made while the server is down are kept in the browser and saved when it returns

## How it works

- **Front end:** one HTML file in plain JavaScript and CSS, with no framework or build step. Screen changes use the View Transitions API.
- **Back end:** a small Python server that uses only the standard library and stores tasks in a JSON file with daily backups. Revision numbers stop two devices overwriting each other.
- **Hosting:** a script creates a Proxmox container and installs the dashboard as a service.
- **Updates:** a dedicated SSH key can only send updates. Each one is checked, backed up and rolled back if the new version doesn't start.

## Try it

Open `index.html` in a browser. It works without a server and saves in that browser.

On a phone, tabs along the bottom show one part at a time. On a wide screen, everything is in view at once.

To use it from several devices, run the server with Python 3 and open `http://localhost:8765`:

```
python server.py
```

`proxmox-setup.sh`, `allow-updates.sh`, `harden-server.sh` and `Update Server.bat` are the scripts used for the Proxmox setup. Replace the `YOUR_...` values before using them.

## Security

There is no login, so run it only on a home network you trust and never expose it to the internet. The server refuses unknown host names and malformed data, and sends a strict Content-Security-Policy.

## Credits

The headings use [Newsreader](https://github.com/productiontype/Newsreader), under the SIL Open Font License.
