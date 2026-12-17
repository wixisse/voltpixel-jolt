# Volt Pixel — battery and energy monitor for Omarchy

A pixel-art battery mark for the [Omarchy](https://omarchy.org) bar and a full
energy readout behind it: level, charging, power draw, runtime, drain rate,
voltage, temperature, health, cycles, CPU load per core, memory, load history
and the processes using the most energy.

![Volt Pixel panel](preview.png)

## Install

One line, using Omarchy's own plugin manager:

```bash
omarchy plugin add https://github.com/wixisse/voltpixel-jolt.git --enable
```

Or fully non-interactive (accepts the trust prompt and uses the default
`right` bar section):

```bash
omarchy plugin add https://github.com/wixisse/voltpixel-jolt.git --enable --yes
```

## Update and remove

```bash
omarchy plugin update io.github.voltpixel.joltpixel
omarchy plugin remove io.github.voltpixel.joltpixel
```

## What it does

- Four-cell battery in the bar with the level beside it: green, amber, orange
  and the theme's urgent colour as the charge drops. A pixel bolt appears beside
  the percentage while charging and turns into a plug with its cord once the
  battery is plugged in and full or has stopped at its charge limit.
- Click the widget for the pixel readout: voltage, cycles, health, power draw,
  runtime estimate and drain rate.
- CPU per-core meter with frequency, package temperature and load averages.
- Memory use, load history graph and the processes with the biggest energy
  impact.
- Power-profile switching between saver, balanced and performance.
- A charge-limit control (80% cap, full, or a one-time top-up) shown only on
  laptops whose firmware exposes a battery threshold through UPower, via
  Omarchy's `omarchy-battery-limit` helper.
- Values stream while the panel is open — core stats roughly once a second and
  the process list on the configurable interval — easing toward each new
  reading instead of jumping on a slow timer.
- The bar re-reads the battery level and charger state every second, so
  unplugging changes the mark immediately without opening the panel.

## Requirements

- Omarchy with the shell plugin system (`omarchy plugin ...`).
- `python3` for the sampler in `bin/jolt-engine`. Everything is read from
  `/sys` and `/proc`; there is no network access. If the laptop firmware hides
  `current_now`/`power_now`, the engine falls back to UPower's energy rate.

## Files

| File | Purpose |
| --- | --- |
| `BarWidget.qml` | Bar widget, popup and live stats |
| `BarBattery.qml` | Animated battery mark in the bar |
| `PixelBattery.qml` | Battery gauge in the popup |
| `CoreBars.qml` | Per-core CPU meter |
| `PixelGraph.qml` | Load-history graph |
| `bin/jolt-engine` | JSON snapshot sampler |
| `engine/` | Optional Rust source, not bundled or invoked |

## License

MIT
