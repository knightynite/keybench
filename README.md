# KeyBench

A macOS typing benchmark that knows which keyboard you are typing on.

Every browser typing test measures your typing. None of them can tell a Magic Keyboard
from a custom 65% build, so results from every board you own land in one undifferentiated
pile. KeyBench reads the HID layer directly, so each test is attributed to the physical
keyboard that produced it, and it can answer the question that actually matters to anyone
with more than one keyboard: **which of these am I genuinely faster on, and is that
difference real or noise?**

![KeyBench](docs/screenshot.png)

## Why this has to be a native app

- **macOS does not tell an app which keyboard produced a keystroke.** There is no device
  identity in an `NSEvent` or a browser `KeyboardEvent`. `IOHIDManager` is the only source
  of vendor ID, product ID, serial and transport.
- **Browsers coarsen event timestamps** as a Spectre mitigation, which destroys the
  sub-millisecond intervals that keyboard comparison and chatter detection depend on. HID
  gives driver-level timestamps on the mach timebase.
- **macOS key auto-repeat is synthesised by the window server** and never reaches the HID
  layer. Every event KeyBench sees is a real physical transition, which is what makes
  switch-bounce detection trustworthy rather than guesswork.

The cost is one Input Monitoring permission. Nothing typed leaves your Mac; there is no
network code in the app at all.

## What it measures

**Typing**
Net and raw WPM, accuracy, consistency (coefficient of variation of raw WPM, using the
same formula as Monkeytype so scores are comparable), CPM, character breakdown, correction
rate, and time to first keypress. Live WPM, accuracy, timer, caret and progress while you
type. Time, word count, quote, code, custom text and zen modes, with numbers and
punctuation toggles.

**Per key and per pair**
Key heatmap by speed or error rate, key-pair latency with same-finger pairs flagged,
dwell time, finger and hand load, hand-alternation rate, and an error taxonomy that
separates substitutions, insertions, omissions and transpositions.

**Hardware**
- **Chatter detection** for switches that bounce and double-fire.
- **Rollover / NKRO** testing, distinguishing the 6-key boot-protocol ceiling from true
  NKRO and finding matrix blocking on specific combinations.
- **Polling rate** estimated from the quantisation of event timing.
- **Key sweep** for dead and sticky keys.

**Comparison**
An interleaved A/B protocol that schedules matched blocks, prompts you to swap keyboards,
gives both boards identical seeded text, alternates the order, and discards the first test
after every swap as warm-up. Results are reported as a difference with a 95% confidence
interval, and it says so plainly when the data cannot separate two keyboards.

**Practice**
Drills weighted toward the key pairs you are measurably slow on, built from that
keyboard's own history.

## Honest limits

- **This is not input latency.** Everything in milliseconds here is an interval between
  keystrokes, not the lag between pressing a switch and seeing a character. Measuring that
  needs a high-speed camera or a hardware jig.
- **Wireless receivers present their own identity, not the keyboard's.** Every board paired
  to one Logitech Unifying or Bolt dongle looks identical. KeyBench detects receivers and
  says so; attribute those by hand.
- **Boards without a serial number are identified by USB port**, so moving one to a
  different port creates a second profile. Use Merge in the Keyboards tab to fix that.
- **Polling rate is inferred, not read from the device.** It cannot see a rate faster than
  you can generate events, and Bluetooth negotiates a variable connection interval rather
  than polling at a fixed rate, so wireless figures are indicative only.
- **The heatmap needs data.** A few hundred keystrokes per keyboard before it means much.

## Install

Requires macOS 14 or later, on Apple silicon.

```bash
git clone https://github.com/knightynite/keybench.git
cd keybench
./Scripts/build.sh
open build/KeyBench.app
```

Grant Input Monitoring when asked. The permission is tied to the code signature, so if you
re-sign with a different identity and the app stops seeing keyboards:

```bash
tccutil reset ListenEvent com.alcybr.KeyBench
```

To build something distributable, set a signing identity:

```bash
KEYBENCH_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./Scripts/build.sh
```

## Command line

The HID layer can be inspected without launching the app, which is the fastest way to
check a keyboard that is behaving oddly:

```bash
KeyBench --devices   # list keyboards with identity, transport and caveats
KeyBench --watch     # stream key events with device attribution and repeat gaps
KeyBench --raw       # dump every HID property on every matched interface
```

## Privacy

All data stays in one SQLite file at
`~/Library/Application Support/KeyBench/keybench.sqlite`. There is no network code.

Background typing measurement is **off by default** and opt-in. When enabled it records
counters only, never characters, words, window titles or application content, and it stops
capturing entirely whenever macOS signals a password field, whenever an excluded app is
frontmost, or whenever you switch it off. The status is always visible in the sidebar.
"Letters only" mode drops digits and symbols. There is a one-click delete for everything it
has recorded that leaves test results intact.

One caveat worth stating: a per-key frequency table over a long period is a statistical
footprint of your typing even with no sequence data in it.

## Development

```bash
swift build
swift test
```

No third-party dependencies. SwiftUI, Swift Charts, IOKit and the system SQLite.

## Architecture

The one design decision worth knowing: character input and physical input are read from
two different sources and joined by timestamp. `NSEvent` is authoritative for *what
character* was produced, since it applies the keyboard layout and handles dead keys and
IME. `IOHIDManager` is the only source of *which device* produced it and of accurate
timing. `EventCorrelator` matches them, and reports the match rate so a session that could
not be attributed is flagged rather than silently trusted.

```
Sources/KeyBenchCore/
  Capture/      IOHIDManager, device identity, NSEvent correlation, permissions
  Test/         typing state machine, scoring, seeded text generation
  Analytics/    per-key and per-pair statistics, error alignment, drills
  Diagnostics/  chatter, rollover, polling rate, key sweep
  Compare/      A/B scheduling and paired statistics
  Background/   opt-in aggregate collection
  Store/        SQLite schema, repositories, export
  UI/           SwiftUI views and themes
```

## Licence

MIT. See [LICENSE](LICENSE).

Shipped word lists are built from public domain works; see
[Resources/corpora/NOTICE.md](Resources/corpora/NOTICE.md).
