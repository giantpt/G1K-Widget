# G1K – G1000 style flight display for ArduPlane on EdgeTX

G1K is a telemetry widget for EdgeTX colour radios. It turns ArduPlane telemetry received over an **ExpressLRS (ELRS)** link into a primary flight display inspired by the Garmin G1000 glass cockpit, with navigation, energy and message pages and voice alerts.

![G1K PFD](docs/images/pfd-boxed.png)

## Features

- **PFD** in three layouts (Boxed, G1000, Clean): attitude with pitch ladder and roll scale, airspeed, altitude MSL and height over home, vertical speed, heading with home and next-waypoint pointers, wind, flight director.
- **NAV** page: HSI with home and waypoint pointers, north-up map with trail, distance and time to the next waypoint.
- **ENERGY** page: voltage, cells, current, power, capacity used and remaining, endurance, efficiency and 5-minute graphs.
- **MESSAGES** page: ArduPilot status messages with severity colours.
- **Voice alerts**: arming, flight modes, telemetry lost/recovered, GPS, failsafes, altitude warning (English voice pack included).
- **Units**: metric (km/h, m) or aviation (kt, ft, ft/min, nm).
- About 8 frames per second on a RadioMaster TX16S.

| G1000 layout | Clean layout |
|---|---|
| ![G1000](docs/images/pfd-g1000.png) | ![Clean](docs/images/pfd-clean.png) |
| **NAV** | **ENERGY** |
| ![NAV](docs/images/nav.png) | ![ENERGY](docs/images/energy.png) |

## Requirements

- EdgeTX **2.11 or later**, colour screen **480×272** (tested on RadioMaster TX16S with EdgeTX 2.12.6)
- ExpressLRS link with telemetry
- **ArduPlane** with CRSF passthrough telemetry:
  - `SERIALx_PROTOCOL = 23` on the receiver port
  - `RSSI_TYPE = 3`
  - add **256** to `RC_OPTIONS`
  - no serial port set to protocol 10

If the Yaapu telemetry script already works on your aircraft over ELRS, nothing needs to change.

## Installation

1. Download the latest ZIP from [Releases](../../releases) (or this repository as a ZIP).
2. Copy `SD/WIDGETS/G1K` into the `WIDGETS` folder of the radio SD card.
3. Copy `SD/SOUNDS/g1k` into the `SOUNDS` folder of the SD card (copy only the `g1k` folder).
4. On the radio, set up a **full-screen** telemetry screen (no top bar, no sliders) and add the widget **G1K PFD**.

Full instructions, aircraft setup, operation and troubleshooting are in the **[User Manual](docs/G1K%20User%20Manual.pdf)**.

## Widget options

| Option | Values | What it does |
|---|---|---|
| Layout | 1 / 2 / 3 | Boxed, G1000, Clean |
| Units | 1 / 2 | Metric or aviation |
| WindTo | off / on | Wind arrow shows where the wind comes from (off) or where it goes (on) |
| Sounds | off / on | Voice alerts |
| Demo | off / on | Simulated flight, no aircraft needed |

ENTER, a tap or the scroll wheel change page: PFD → NAV → ENERGY → MESSAGES.

## Reporting problems

Open an [issue](../../issues) with the radio model, EdgeTX version, ArduPlane version, ELRS packet rate and telemetry ratio, and a photo of the screen.

## License

**Personal, non-commercial use only.** You may use G1K on your own radios and share the unmodified package free of charge. Commercial use, selling and distributing modified versions require written permission. See [LICENSE.txt](LICENSE.txt).

G1K is an independent project, not affiliated with or endorsed by Garmin, ArduPilot, ExpressLRS, EdgeTX or Yaapu. It is a pilot aid, not a certified flight instrument.

## Credits

Written from scratch for EdgeTX. Inspired by the Yaapu FrSky Telemetry Script, whose CRSF passthrough work made ArduPilot telemetry over CRSF possible, and by the Garmin G1000 flight deck.
