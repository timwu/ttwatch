# TomTom GPS Watch USB Battery Protocol (`0x1A` & `0x23`)

This document describes the USB HID battery telemetry commands decoded empirically from a TomTom Spark Cardio watch while monitoring charging over USB (`2026-12-06`).

---

## 1. Tested Device & Firmware

| Field | Value |
| --- | --- |
| USB Vendor:Product ID | `1390:7477` (`TOMTOM_VENDOR_ID` / `TOMTOM_SPARK_CARDIO_PRODUCT_ID`) |
| Watch Product ID | `0xd8070000` |
| Firmware Version | `1.7.64` |
| BLE Version | `1030828` (`0x000FBAAC`) |
| Watch Name / Serial | `Sparky` / `HN2126G00345` |

---

## 2. USB HID Packet Framing

As implemented in `send_packet()` (`src/libttwatch.cpp:209-315`):

- **Endpoints & packet sizes**:
  - **Spark / Runner 2 / Runner 3 / Touch** (`PID` `0x7475`, `0x7477`, `0x7480`): Interrupt OUT endpoint `0x02`, Interrupt IN endpoint `0x81`, fixed 256-byte zero-padded TX packets (`packet_size = 256`), 256-byte RX buffer.
  - **Multisport / Runner** (`PID` `0x7474`): Interrupt OUT endpoint `0x05`, Interrupt IN endpoint `0x84`, `tx_length + 4`-byte TX packets, 64-byte RX buffer.
- **Packet header layout**:
  - **TX**: `09 <len> <seq> <msg_id> [payload...]` where `len = tx_length + 2`
  - **RX**: `01 <len> <seq> <msg_id> [payload...]` where `len = rx_length + 2`

---

## 3. Command `0x1A` (`MSG_UNKNOWN_1A`) — Battery Voltage (mV)

- **TX**: `09 02 <seq> 1A` (`tx_length = 0`, zero-padded to 256 bytes on Spark/Touch)
- **RX**: `01 06 <seq> 1A <B0> <B1> <B2> <B3>` (`rx_length = 4`)

### Decoding

- **Format**: Unsigned 32-bit big-endian integer (`(B0 << 24) | (B1 << 16) | (B2 << 8) | B3`).
- **Meaning**: **Battery terminal voltage in millivolts (mV)**.

### Observed Behavior

- **Pre-run USB charging (~42% SoC)**: Climbed monotonically from `3862 mV` (`0x00000F16`) to `3869 mV` (`0x00000F1D`).
- **Post-run USB charging (71% → 99% SoC)**: Climbed monotonically from `4037 mV` (`0x00000FC5`) up to `4319 mV` (`0x000010DF`) right before charge termination, consistent with a 4.35 V high-voltage Li-ion/LiPo cell.
- **Charge termination & relaxation**: At the moment charging terminated (`0x23` reaching `100%` and clearing the charging flag), voltage immediately dropped by `90 mV` (`4319 mV` → `4229 mV`) as charging current shut off, then continued relaxing downward toward open-circuit voltage (`4229` → `4207` → `4192` → `4187 mV`) over the next ~7.5 minutes.

---

## 4. Command `0x23` (`MSG_UNKNOWN_23`) — State of Charge & Charging Flag

- **TX**: `09 02 <seq> 23` (`tx_length = 0`, zero-padded to 256 bytes on Spark/Touch)
- **RX**: `01 05 <seq> 23 <B0> <B1> <B2>` (`rx_length = 3`)

### Byte-by-Byte Decoding

| Byte | Type / Range | Meaning | Observed Behavior |
| --- | --- | --- | --- |
| `B0` | `uint8_t` (`0`–`100` / `0x00`–`0x64`) | **Battery state of charge (%)** | Climbs from `40–43` (pre-run) and `71` → `100` (post-run). |
| `B1` | `uint8_t` (`0x00` or `0x01`) | **Charging state flag** | `0x01` while actively charging; flips to `0x00` immediately at charge termination (`B0 == 100`). |
| `B2` | `uint8_t` | **Unknown / reserved** | Always `0x00` across every USB-connected sample (both active charging and post-termination). |

### Detailed Notes on `B0` and `B1`

- **Voltage-to-SoC curve (`B0`)**:
  - Linear across `72%`–`97%` (`4044`–`4245 mV`): `pct ≈ 0.12484 * mV - 433.16` (~`8.01 mV/%`, max residual `0.45%` across samples #1–#10).
  - Non-linear / piecewise across the full curve: extrapolating the `72%`–`97%` slope down to `3862 mV` would give `49.0%`, whereas the watch reported `40%`–`42%` (`3862 mV`); above `97%` (`4245 mV`), CV taper raises voltage faster per percent (`98%` at `4279 mV`, `99%` at `4319 mV`).
- **Live ADC jitter**: Consecutive `0x23` queries sent ~3–4 ms apart during active charging occasionally differed by ±1–2% (e.g., `42`/`40`, `43`/`42`, `72`/`71`, `76`/`75`, `77`/`78`, `81`/`80`, `92`/`93`), indicating unsmoothed ADC-derived evaluation when charging current is flowing.
- **Full-charge latching**: Once `B1` transitioned from `0x01` to `0x00` at charge termination, `B0` stayed latched at `100` (`0x64`) with zero jitter across all subsequent reads, even as `0x1A` relaxed from `4229 mV` down to `4187 mV`.

---

## 5. Ruled-Out Undocumented Opcodes (`0x0D`, `0x1F`, `0x22`)

The remaining undocumented opcodes sent by `ttwatch_send_startup_message_group()` (`src/libttwatch.cpp:1069-1086`) remained completely invariant across all battery states from ~40% through 100% and post-charge relaxation:

| Opcode | Symbol | RX Length | Constant Payload Observed |
| --- | --- | --- | --- |
| `0x0D` | `MSG_UNKNOWN_0D` | 20 bytes | `00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00` |
| `0x1F` | `MSG_UNKNOWN_1F` | 4 bytes | `FF FF FF FF` |
| `0x22` | `MSG_UNKNOWN_22` | 1 byte | `00` (on both calls) |

---

## 6. Empirical Charge Log

### Pre-Run Baseline (Charging from ~42%)

Captured via `ttwatch --packets --list-races` (monotonically timed in seconds via `CLOCK_MONOTONIC`):

| Monotonic Time (s) | `0x1A` Hex | `0x1A` (mV) | `0x23` Call 1 Hex | `0x23` Call 1 | `0x23` Call 2 Hex | `0x23` Call 2 |
| --- | --- | --- | --- | --- | --- | --- |
| `475510.214` | `00 00 0F 16` | `3862` | `2A 01 00` | `[42, 1, 0]` | `28 01 00` | `[40, 1, 0]` |
| `475527.453` | `00 00 0F 17` | `3863` | `2A 01 00` | `[42, 1, 0]` | `2A 01 00` | `[42, 1, 0]` |
| `475547.444` | `00 00 0F 1D` | `3869` | `2B 01 00` | `[43, 1, 0]` | `2A 01 00` | `[42, 1, 0]` |

### Post-Run Charge Curve Through Termination (71% → 100% + Relaxation)

Two pre-schedule baseline reads (`16:03:25`, `16:03:54 PST`) followed by the 15 scheduled samples (`#1`–`#15`) and an intermediate observation at `16:45:42 PST`:

| Sample | Local Time (PST) | `0x1A` Hex | `0x1A` (mV) | Δ mV | `0x23` Call 1 Hex | `0x23` Call 1 | `0x23` Call 2 Hex | `0x23` Call 2 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Pre-1 | `2026-12-06 16:03:25` | `00 00 0F C5` | `4037` | — | `47 01 00` | `[71, 1, 0]` | `47 01 00` | `[71, 1, 0]` |
| Pre-2 | `2026-12-06 16:03:54` | `00 00 0F CA` | `4042` | `+5` | `48 01 00` | `[72, 1, 0]` | `47 01 00` | `[71, 1, 0]` |
| `#1` | `2026-12-06 16:05:13` | `00 00 0F CC` | `4044` | `+2` | `48 01 00` | `[72, 1, 0]` | `48 01 00` | `[72, 1, 0]` |
| `#2` | `2026-12-06 16:06:29` | `00 00 0F CF` | `4047` | `+3` | `48 01 00` | `[72, 1, 0]` | `48 01 00` | `[72, 1, 0]` |
| `#3` | `2026-12-06 16:09:28` | `00 00 0F DB` | `4059` | `+12` | `4A 01 00` | `[74, 1, 0]` | `4A 01 00` | `[74, 1, 0]` |
| `#4` | `2026-12-06 16:12:27` | `00 00 0F EA` | `4074` | `+15` | `4C 01 00` | `[76, 1, 0]` | `4B 01 00` | `[75, 1, 0]` |
| `#5` | `2026-12-06 16:15:28` | `00 00 0F FD` | `4093` | `+19` | `4D 01 00` | `[77, 1, 0]` | `4E 01 00` | `[78, 1, 0]` |
| `#6` | `2026-12-06 16:18:31` | `00 00 10 15` | `4117` | `+24` | `51 01 00` | `[81, 1, 0]` | `50 01 00` | `[80, 1, 0]` |
| `#7` | `2026-12-06 16:21:27` | `00 00 10 32` | `4146` | `+29` | `54 01 00` | `[84, 1, 0]` | `54 01 00` | `[84, 1, 0]` |
| `#8` | `2026-12-06 16:24:28` | `00 00 10 51` | `4177` | `+31` | `58 01 00` | `[88, 1, 0]` | `58 01 00` | `[88, 1, 0]` |
| `#9` | `2026-12-06 16:27:25` | `00 00 10 6F` | `4207` | `+30` | `5C 01 00` | `[92, 1, 0]` | `5D 01 00` | `[93, 1, 0]` |
| `#10` | `2026-12-06 16:30:24` | `00 00 10 95` | `4245` | `+38` | `61 01 00` | `[97, 1, 0]` | `61 01 00` | `[97, 1, 0]` |
| `#11` | `2026-12-06 16:33:28` | `00 00 10 B7` | `4279` | `+34` | `62 01 00` | `[98, 1, 0]` | `62 01 00` | `[98, 1, 0]` |
| `#12` | `2026-12-06 16:36:29` | `00 00 10 DF` | `4319` | `+40` | `63 01 00` | `[99, 1, 0]` | `63 01 00` | `[99, 1, 0]` |
| `#13` | `2026-12-06 16:39:25` | `00 00 10 85` | `4229` | `-90` | `64 00 00` | `[100, 0, 0]` | `64 00 00` | `[100, 0, 0]` |
| `#14` | `2026-12-06 16:42:29` | `00 00 10 6F` | `4207` | `-22` | `64 00 00` | `[100, 0, 0]` | `64 00 00` | `[100, 0, 0]` |
| Mid | `2026-12-06 16:45:42` | `00 00 10 60` | `4192` | `-15` | `64 00 00` | `[100, 0, 0]` | `64 00 00` | `[100, 0, 0]` |
| `#15` | `2026-12-06 16:46:55` | `00 00 10 5B` | `4187` | `-5` | `64 00 00` | `[100, 0, 0]` | `64 00 00` | `[100, 0, 0]` |

---

## 7. Notes for Future `ttwatch` Implementation & Caveats

- **Existing calls in `libttwatch`**: `ttwatch_send_message_group_1()` (`src/libttwatch.cpp:1054-1066`) already sends `MSG_UNKNOWN_1A` (4-byte response) and `MSG_UNKNOWN_23` (3-byte response, twice), passing `rx_data = 0` so the responses are currently discarded.
- **Direct query**: After `ttwatch_open()`, a helper can query battery telemetry directly without enumerating files:
  ```c
  uint8_t mv_buf[4], status_buf[3];
  send_packet(watch, MSG_UNKNOWN_1A, 0, 0, 4, mv_buf);
  send_packet(watch, MSG_UNKNOWN_23, 0, 0, 3, status_buf);
  uint32_t voltage_mv = (mv_buf[0] << 24) | (mv_buf[1] << 16) | (mv_buf[2] << 8) | mv_buf[3];
  uint8_t percent     = status_buf[0];
  uint8_t charging    = status_buf[1];
  ```
  This uses the shared `send_packet()` transport (`src/libttwatch.cpp:209-315`), so it works identically over Linux `libusb` and macOS `IOHID`.
- **`--packets` TX logging quirk**: `print_packet(uint8_t *packet, uint8_t size)` (`src/libttwatch.cpp:194`) takes `uint8_t size`. On Spark/Touch (`packet_size = 256`), `size` overflows to `0`, so `--packets` suppresses TX lines while still printing RX lines.
- **Caveats / open questions**:
  - Earlier community captures on older TomTom Runner / Multisport (`0x7474`) hardware reported `0x23` returning `65 00 00` (`101`) or `66 00 00` (`102`) when full; any future parser should tolerate or clamp `B0 > 100` rather than rejecting it.
  - `B2` (`0x23[2]`) remained `0x00` throughout normal USB charging; whether it carries fault/temperature flags or another status bitmask is unverified.
  - Note that `.ttbin` activity files also contain tag `0x49` (5 bytes total, 4-byte payload) logged periodically during runs (not live USB polling); its encoding on this firmware appears distinct from `0x1A`/`0x23` and was not part of this USB protocol capture.
