# TTW — TotalTokenWidget

A trophy display for your **all-time LM Studio token count**, shown as a desktop widget on Windows.

TTW reads LM Studio's own logs and keeps a running total of every token you've used, with an animated count-up, a metallic number with a light sweep, and tiers from **Bronze** to **Legend** to work up through. You can drag it anywhere, resize it, or double-click it to fill a screen. A small case or AIO-cooler screen works well.

- **Counts everything LM Studio runs:** chats in the LM Studio window *and* requests to the local server/API.
- **Nothing to install:** it's plain Windows PowerShell 5.1, which is built into Windows 10 and 11. No Node, Python or installer.
- **Running total:** TTW keeps its own record, so the total never goes down when LM Studio deletes old logs.
- **Local only:** nothing leaves your machine. TTW makes no network calls.

## What it shows

| | |
|---|---|
| **Total** | All-time tokens, in a metal colour that matches your tier. The number glows when new tokens arrive and flares when you reach a new tier. |
| **Tier** | The current tier, plus a progress bar to the next one |
| **Today** | Tokens used today |
| **Best day** | Your highest day so far |
| **Requests** | Total number of requests LM Studio has finished |

**Tiers:** Bronze 0 → Silver 1M → Gold 10M → Platinum 50M → Diamond 250M → Ruby 1B → Legend 5B

## Install

1. Download this repo (**Code → Download ZIP**). Before extracting, right-click the ZIP → **Properties** → tick **Unblock**, so Windows doesn't flag the scripts.
2. Extract it anywhere, e.g. `D:\TTW`.
3. Double-click **`Start TTW.vbs`**.

The first time it runs, TTW counts all the LM Studio logs already on disk, so you start with your existing history.

## Using it

- **Move:** drag the widget anywhere.
- **Resize:** drag an edge or corner.
- **Fill a screen:** double-click. Double-click again to shrink it back.
- **Right-click menu:** Refresh now, Fill this screen, Always on top, Reset size and position, Open folder, Exit.
- TTW remembers its position, size and settings.

| File | What it does |
|---|---|
| `Start TTW.vbs` | Starts the widget (no console window) |
| `Stop TTW.cmd` | Closes it |
| `Check Totals.cmd` | Prints your numbers in a console |
| `Start With Windows.cmd` / `Remove From Startup.cmd` | Turns starting TTW at sign-in on or off |

### On a case or AIO-cooler screen

If your case or cooler screen can work as a normal Windows display, drag TTW onto it and double-click. For the MSI MEG CoreLiquid E15, that's **MSI Center → EZ Display → Extended Mode**. Set `"rotation"` in `config.json` if the screen shows up rotated in Windows. `pixelShift` (on by default) moves the contents a few pixels every few minutes to help protect OLED panels from burn-in.

## How it counts

LM Studio's inference engine writes a line like this to `%USERPROFILE%\.lmstudio\server-logs` for every request it finishes, whether it came from the chat window or the API:

```
slot release: id 2 | task 2087 | stop processing: n_tokens = 2925, truncated = 0
```

`n_tokens` is the full context for that request: its prompt plus the reply. TTW adds these numbers up and remembers how far it has read in each log. It saves tokens and requests per day in `state.json`.

> **Note:** each request counts its whole prompt, so a long chat counts its earlier messages again on every turn. That's the same as the `total_tokens` an API returns, so the total grows quickly. It reflects how much work your GPU has done, not how many unique words were written.

## Config

Edit `config.json`, then restart TTW.

| Key | Default | |
|---|---|---|
| `refreshSeconds` | `5` | How often to check for new tokens |
| `rotation` | `0` | `0`, `90`, `180` or `270` |
| `topmost` | `false` | Start "always on top" (the right-click menu overrides this) |
| `accentColor` | `#FF2A1A` | Main colour: glow, frame, progress bar |
| `textColor` / `dimColor` | | Stat numbers / small labels |
| `showLive` | `true` | Show the pulsing LIVE dot |
| `shine` | `true` | Turn the light sweep across the number on or off |
| `pixelShift` | `true` | Move the contents a few pixels every 3 minutes (protects OLED screens) |
| `startingTotal` | `0` | Added to the total, e.g. usage from before your oldest log |
| `lmStudio.logFolder` | `""` | Only needed if you've moved your LM Studio folder |

To reset to zero, close TTW, delete `state.json`, and start TTW again.

## Limitations

- **Windows only.** It uses PowerShell 5.1 and WPF.
- **It depends on an undocumented log line.** The `slot release … n_tokens` line isn't an official LM Studio interface. An LM Studio update, or turning off verbose server logging (**Developer** tab), could stop it from counting.
- **Lightly tested.** It has been built and used on one Windows PC. Issues and PRs are welcome.

## License

MIT
