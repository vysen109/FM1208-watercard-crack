# FM1208 / FMCOS Water-Card Security Research: A Keyless, Non-Destructive Read/Write Method via MITM Keep-Alive

> **⚠️ Disclaimer and Terms of Use (read first)**
> - This project is provided **for learning, protocol study, and authorized laboratory security research only**. All experiments were performed on lab-owned cards and a lab terminal.
> - **Any use for illegal purposes in the real world is strictly prohibited**, including but not limited to unauthorized reading, cloning, or modification of other people's access cards, campus cards, water cards, transit cards or payment cards, or attacking, bypassing, defrauding or profiting from real production systems or terminals.
> - This repository contains **no real card UIDs, random numbers, ciphertexts, balance records or other experimental data**. `<UID>`, `<RND>`, `<CE>`, `<17B>` are placeholders; all sample values are fictitious.
> - If you find a similar design issue in a real system, please practice **responsible disclosure** via the vendor or a national vulnerability database (e.g. CNVD) rather than public exploitation.
> - Using, cloning or referencing this repository means you have read and agreed to the MIT License and its Additional Terms in [LICENSE](LICENSE) (**no commercial use, no illegal use**). You are solely responsible for any consequences of misuse.

**Author**: [vysen109](https://github.com/vysen109) (ZenRiver)
**Languages**: [简体中文 README](README.md) ｜ English

---

## Abstract

This repository presents the methodology and implementation path of a **keyless, non-destructive MITM keep-alive attack** against FM1208/FMCOS-based water-card systems, studied strictly in an authorized lab environment.

FMCOS access control is bound to a per-session **security status** register rather than to the identity of the reader. A genuine card issues an 8-byte challenge `<RND>` via `GET CHALLENGE`; the terminal returns `<CE> = 3DES_K(<RND>)` via `EXTERNAL AUTH`; once verified, the card elevates its security status for the remainder of the RF session. The setup uses **two Proxmark3 boards**. The old board holds the genuine card and keeps the RF field alive (the card performs every 3DES operation); the new board emulates the same card toward the terminal by replaying that exact `<RND>` (using iceman's `SIM_APDU` capability plus a Lua response table). The script intercepts the terminal-generated `<CE>` and forwards it to the genuine card, which then enters the authenticated state. We can subsequently read or update the 17-byte business record directly — **without knowing the key, without guessing keys, without consuming authentication retry counters, and without modifying any key, permission or application structure**.

The repository contains only the method, prerequisites, hardware/firmware versions, protocol-level implementation steps, a record-format reversing methodology (with fictitious examples), and a GUI helper. **No real card UIDs, RND/CE values, raw traces or balance records are retained.** For learning and authorized lab research only — **commercial use and illegal use are strictly prohibited** (see the Additional Terms in [LICENSE](LICENSE)).

---

## One-Sentence Summary

A **keyless, counter-preserving, non-destructive** read/write technique: two Proxmark3 boards let the genuine card perform the cryptographic computation while an emulated card talks to the terminal; the man-in-the-middle simply forwards the terminal's real `EXTERNAL AUTH` ciphertext to the genuine card, entering a legitimate **authenticated session**. The one essential condition: **the genuine card must stay online**.

> Full method paper: [`docs/00_MITM保活方法与实现路径.md`](docs/00_MITM保活方法与实现路径.md) (Chinese; this README summarizes it in English).

---

## Why It Works Without the Key

FM1208-10 (FMCOS) grants access according to the card's internal **security status**, not according to "who is talking":

1. Security status starts at 0 (unauthenticated); `READ / UPDATE` on protected files is rejected (`6982`).
2. `GET CHALLENGE` makes the card produce an 8-byte `<RND>`; the terminal computes `<CE> = 3DES_K(<RND>)` with the shared 3DES key K and sends it back via `EXTERNAL AUTH`.
3. After successful verification, the card elevates its security status **for the rest of the RF session** — subsequent reads/writes in the same session are allowed.
4. As long as the field stays on and no DF is re-selected, the state persists. The card never verifies whether the current reader is the same terminal that authenticated.

**Exploitation point**: the genuine card produces `<RND>` first and holds the field (old board, `-k`); the emulated card replays the same `<RND>` to the terminal; the terminal emits a **genuine, correctly computed** `EXTERNAL AUTH <CE>`; the script forwards `<CE>` to the genuine card, which returns `9000` and elevates its state. The old board then performs `READ RECORD` / `UPDATE RECORD` inside the authenticated session.

| Property | Meaning |
|---|---|
| **Keyless** | K is never known or needed; all 3DES operations happen inside the genuine card; no key is stored in the tooling |
| **Non-destructive** | No key guessing, no self-made CE sent to the genuine card, no retry-counter consumption, no key/permission/application modification |
| **Verifiable** | Read-only mode performs zero writes; writes target only the business record and must be read back byte-for-byte identical |

---

## Prerequisites

> Missing any item causes a failure at the corresponding stage. These are objective protocol requirements, not operational tricks.

### A. Card and Terminal (Protocol)

| # | Requirement |
|---|---|
| 1 | Card is an **FM1208-series CPU card (FMCOS)** with ISO14443-4 ATS and APDU support (plain MIFARE Classic does not work) |
| 2 | Terminal flow includes `GET CHALLENGE → EXTERNAL AUTH → READ/UPDATE` |
| 3 | After authentication, security status persists for the whole RF session; later reads/writes need no re-authentication and are not bound to a reader identity |
| 4 | `<RND>` is generated by the **card** via `GET CHALLENGE`, and `<CE>` depends only on `<RND>` and K (so the emulator can pre-place the challenge) |
| 5 | The genuine card stays online with an uninterrupted RF field (it is the only key oracle) |
| 6 | Protected files are guarded solely by this external authentication (no extra PIN / internal auth / MAC / secure messaging) |
| 7 | The target business record format and checksum are already reversed (see `docs/02`) |

### B. Hardware

| Role | Setup | Purpose |
|---|---|---|
| Old board (card side) | A Proxmark3 supporting `hf 14a apdu -s / -k / -d` | Holds the genuine card: obtain `<RND>`, keep the field alive, read/write in the authenticated session |
| New board (emulator side) | A Proxmark3 supporting **APDU-level card emulation (SIM_APDU)** | Presented to the terminal: runs a Lua script answering APDUs |
| Terminal | A **lab** water dispenser / reader | Triggers one normal read cycle and emits the real `EXTERNAL AUTH` |
| Host | Windows / Linux PC with both boards attached | Runs the orchestrator (GUI or script) |
| Cables (optional) | USB extension / hub | Place the new board on the terminal's antenna area while keeping both boards apart |

### C. Software and Firmware

| # | Requirement |
|---|---|
| 1 | New-board firmware includes `FLAG_SIM_APDU` (merged into iceman master on 2026-11-29) and `hf_14a_simapdu.lua`; the `proxmark3-max` fork and older firmware lack it |
| 2 | New board can run a custom Lua responder with a chosen UID and a **preset `<RND>`** (`tools/waterapp_sim.lua`) |
| 3 | Old-board client supports `hf 14a apdu -s -k -d` (`-k` keeps the RF field on) |
| 4 | Host has Python 3.8+ (the GUI uses standard-library tkinter only) |

### D. Version Snapshot (Environment Used for Validation)

| Item | Model / Version |
|---|---|
| Old board (card side) | **Proxmark3 Max** (USB `VID:PID = 9AC4:4B8F`); firmware fork `rfidreadermaker/proxmark3-max`, build date **2024-11-27**; client `PM3MaxGUI_260415` (`proxmark3.exe`; has `hf 14a apdu/sniff`; **no** `hf fmcos`, **no** `SIM_APDU`) |
| New board (emulator side) | **Proxmark3 Easy** (AT91SAM7S512, 512 KB flash); pre-flashed iceman firmware (bootrom v4.21611); finally running a **self-compiled** `RfidResearchGroup/proxmark3` master firmware (source 2026-12-24, commit `e52cfb656`; `version` prints `Iceman/master/release (git)-suspect e52cfb656`); client built from the same tree; includes `FLAG_SIM_APDU` and `hf_14a_simapdu.lua` |
| Lab card | Fudan Micro **FM1208-10** (CPU + MIFARE Classic 1K; ATQA `0004`, SAK `28`, ATS `10 78 80 90 02 20 90 00 00 00 00 00 <UID>`, FMCOS) |
| Terminal | Lab water dispenser (ISO14443-A / FMCOS `waterapp` flow; exact model not recorded; no other models tested) |
| Host | Windows x64; Python 3.8+ (tkinter stdlib) |
| Build environment (new board) | ProxSpace2 (MSYS2 + GCC); no source modifications needed |

> Self-check: on the new board `script run hf_14a_simapdu -h` prints help; on the old board `hf 14a apdu -s -d 00A40000023F00` returns the PSE FCI.

### E. Non-Destructive Operating Discipline

1. Never guess or brute-force keys; never send a fabricated `EXTERNAL AUTH` ciphertext to the genuine card (it would consume retry counters and may lock the card);
2. Forward **only** the `<CE>` produced live by the terminal;
3. Do not modify keys, permissions or application structure; writes are limited to the business record (17 bytes, records 1/2);
4. Always read back and compare byte-for-byte after writing; cap the number of retries;
5. Leave the session cleanly after the experiment; the card's usability is unchanged.

---

## Implementation Path (4-Step Keep-Alive Flow)

```text
┌──────────────────┐  ① SELECT → GET CHALLENGE → <RND> (-k keep field)  ┌──────────────┐
│ Genuine card +   │ ◄──────────────────────────────────────────────── │ Host program │
│ old board        │                                                   │ (mitm_app)   │
└────────┬─────────┘                                                   └──────┬───────┘
         │ ④ EXTERNAL AUTH <CE> → 9000 (state elevated)                      │ ② start fake card
         │ ⑤ READ / UPDATE RECORD                                          │   waterapp_sim -u <UID> -r <RND>
         ▼                                                                 ▼
   authenticated session                              ┌──────────────────────────────┐
   (read / write allowed)                             │ New board (fake card) on the │
                                                      │ terminal's antenna area      │
                                                      └──────────────┬───────────────┘
                                                                     │ ③ terminal: GET CHALLENGE → same <RND>
                                                                     │             EXTERNAL AUTH <CE>
                                                                     ▼
                                                              ┌──────────────┐
                                                              │ Lab terminal │
                                                              └──────────────┘
```

1. **Get the challenge and keep alive**: old board runs `SELECT 3F00 → SELECT 3F01 → GET CHALLENGE`, obtains `<RND>`, keeps the RF field on with `-k`; the card must not move.
2. **Start the emulator**: new board runs `script run waterapp_sim -u <UID> -r <RND>` and is placed on the terminal's antenna area; the Lua table answers `SELECT / GET CHALLENGE / EXTERNAL AUTH / READ / UPDATE` in order.
3. **Intercept and forward `<CE>`**: the terminal sends `EXTERNAL AUTH <CE>`; the script prints `<CE>`; the host immediately sends it through the old board to the genuine card, which replies `9000`.
4. **Read/write and verify**: the genuine card is now authenticated. Old board runs `SELECT 0015 → READ RECORD`. For a write, build the new record, send `UPDATE RECORD 01`, `UPDATE RECORD 02`, then read back and compare.

### 17-Byte Business Record Format (this case)

| Offset | Length | Field |
|---|---|---|
| 0–3 | 4 | Balance, u32 little-endian, unit 0.01 CNY |
| 4–7 | 4 | Cumulative amount, u32 little-endian |
| 8–10 | 3 | Date, BCD `YY-MM-DD` |
| 11–13 | 3 | Time, BCD `HH:MM:SS` |
| 14–15 | 2 | Sequence number, u16 little-endian (+1 per write) |
| 16 | 1 | Checksum = `sum(bytes[0..15]) & 0xFF` |

Update rule: `cumulative = max(0, total − target)`, current time, sequence +1, recompute checksum; records 1 and 2 carry the same 17 bytes. The reversing methodology and a fictitious example are in `docs/02`.

### Lab Validation (data redacted)

In the authorized lab environment, read-only checks and record writes were verified on several lab cards: `EXTERNAL AUTH → 9000`, `UPDATE RECORD 1/2 → 9000`, and read-back matched the written record. **No specific UIDs, random numbers, ciphertexts, balances or record data are published in this repository.**

---

## Data and Privacy Policy

- This repository contains **no** real card UIDs, `<RND>`, `<CE>`, raw traces, balance/transaction records, keys or vendor backdoor keys.
- All sample records, challenges and ciphertexts are **fictitious placeholders** (`<UID>`, `<RND>`, `<CE>`, `<17B>`).
- The 0015 data and 17-byte record in `tools/waterapp_sim.lua` are **placeholder samples**; replace them with data obtained in your own authorized environment before use.
- Public blog/article titles in the acknowledgements are cited only as sources; their content is not included here.

---

## Boundaries and Limitations

- **No cloning to blank cards**: blank FM1208 cards of the same family typically only have MF/PSE (`SELECT 3F01` → `6A82`) and no `waterapp` file system; moreover K cannot be exported, so a blank card cannot pass terminal authentication.
- **The fake card is useless alone**: without the genuine card it cannot produce a valid `<CE>`.
- **Not a key recovery**: the method bypasses "knowing the key"; it does not obtain K.
- **Requires terminal cooperation**: the terminal must perform one genuine read cycle (the tool waits up to 60 s); flows without `GET CHALLENGE/EXTERNAL AUTH` do not qualify.
- **Not a universal bypass**: it only applies to FMCOS flows meeting the prerequisites above; other models/flows need fresh sniffing and analysis.

---

## Repository Layout

```text
.
├── README.md                                  # Chinese main document
├── README_EN.md                               # English README (this file)
├── LICENSE                                    # MIT + Additional Terms (no commercial / no illegal use)
├── docs/
│   ├── 00_MITM保活方法与实现路径.md             # Method paper: principle, prerequisites, 7 stages, failure modes
│   ├── 01_协议嗅探与文件结构分析方法.md         # Sniffing, read-only probing, auth-mechanism assessment
│   └── 02_记录格式逆向方法.md                  # Differential analysis, field/checksum inference, fictitious example
└── tools/
    ├── mitm_app.py                            # Desktop GUI (tkinter): board detection, balance read/write, read-back verify
    └── waterapp_sim.lua                       # Proxmark3 fake-card Lua responder (placeholder sample data)
```

> Only methodology docs and tool source are kept; original lab reports, raw captures and concrete data are not published.

---

## Quick Start

### 1. Environment

- Connect the old board (Proxmark3 Max + proxmark3-max 2024-11-27 client) and the new board (Proxmark3 Easy + iceman master `e52cfb656` with `FLAG_SIM_APDU`) to the PC.
- Copy `tools/waterapp_sim.lua` into the new board client's `luascripts/` directory.
- Close any other Proxmark client/GUI occupying the serial ports.

### 2. Configure `tools/mitm_app.py`

Edit the paths at the top of the script or set the environment variables:

| Variable | Meaning |
|---|---|
| `PM3_OLD_EXE` / `PM3_OLD_CWD` | Old-board `proxmark3.exe` path and working directory |
| `PM3_NEW_EXE` / `PM3_NEW_CWD` | New-board `proxmark3.exe` path and working directory |
| `PM3_NEW_PATH_PRE` | `PATH` prefix for the new-board client (MSYS2 runtime dirs) |
| `PM3_OLD_SERIAL_HINT` | USB serial hint to distinguish the old board (falls back to enumeration order if unset) |

Launch: `python tools\mitm_app.py` (Windows, Python 3.8+, stdlib only).

### 3. Placement

- **Old board**: genuine card flat and centered on the antenna, fully stationary; board connected to the PC.
- **New board**: placed on the terminal's card-reading area, no card on it.
- Keep the two boards apart; do not stack them.

### 4. Operation

1. Open the GUI and confirm the "old board (card side) / new board (emulator side)" COM ports (change manually or click Refresh if wrong).
2. Click **"① Read balance"**: UID read → old board gets `<RND>` and keeps the field → new board starts the emulator → wait for the terminal's `EXTERNAL AUTH` (up to 60 s) → forward it to the genuine card → read the record. **Trigger one normal read cycle on the terminal during this window.**
3. Enter a target amount → click **"② Modify balance & verify by read-back"**: writes records 1/2 and reads back; success shows "写入成功 · 已回读验证".
4. Logs are written to `logs/` (ignored by `.gitignore`).

> The manual APDU command templates for stages 2–6 are in `docs/00` §4 (Chinese).

### FAQ

| Symptom | Cause / Fix |
|---|---|
| New board reports fake card not ready | Board is stuck in previous emulation state; press its physical button, wait 1 s and retry |
| No UID / no response from genuine card | Card not centered on the old-board antenna; adjust and retry |
| No `EXTERNAL AUTH` within 60 s | New board not on the terminal antenna area, or terminal did not start reading |
| Genuine card rejects `<CE>` (no `9000`) | Card moved (RND session lost) or mismatched `<CE>`; retry from the read step |
| Serial port cannot be opened | Another PM3 client is occupying it; close, refresh and select the COM port manually |

---

## Acknowledgements

This work benefits from the following public projects and articles:

| Project | Link | What was referenced |
|---|---|---|
| **lyc8503/FM1208_scripts** + blog | <https://github.com/lyc8503/FM1208_scripts> · <https://blog.lyc8503.net/post/reverse-nju-cpu-card/> | Open research on same-type FM1208 SAK28 campus cards; **earliest public source of the MITM/keep-alive idea**; sniff→APDU→emulation methodology; their `proxmark3_emulate.patch` approach was reviewed, and we ultimately used iceman's native `simapdu` |
| **RfidResearchGroup/proxmark3** (iceman) | <https://github.com/RfidResearchGroup/proxmark3> | Firmware and client; `FLAG_SIM_APDU` (merged 2026-11-29) and `hf_14a_simapdu.lua` are the foundation of the emulator side; `doc/fmcos.md` for FMCOS commands and security status |
| **klks/fmcos-python** | <https://github.com/klks/fmcos-python> | Reference for FMCOS command, permission and file-system manuals |
| **nfcgate/nfcgate** (+ server, mitm) | <https://github.com/nfcgate/nfcgate> | Android NFC relay/MITM research framework; used for early feasibility study of a phone-based keep-alive setup |
| **gao19970120/fmcosByPn532** | <https://github.com/gao19970120/fmcosByPn532> | Low-cost PN532 + FM1208 hardware route reference |
| **wh201906/Proxmark3GUI** | <https://github.com/wh201906/Proxmark3GUI> | Proxmark3 GUI ecosystem reference |
| **kazutoiris/pm3-fudan** | <https://github.com/kazutoiris/pm3-fudan> | FM1208 / M1 backdoor research scripts (for awareness only) |
| **ProxSpace2** | Community MSYS2 build environment | Self-compiling the iceman master firmware and client for the new board |

> All items above are public references; the method write-up, scripts, GUI and documentation in this repository were produced independently. If any attribution is inappropriate, please let us know and we will correct/remove it promptly.

---

## License

- The entire repository (code and docs) is licensed under the **MIT License with Additional Terms**: on top of MIT, **any commercial use and any illegal use are strictly prohibited** (see *Additional Terms* in [LICENSE](LICENSE)).
- If you do not agree with the Additional Terms, do not use, copy or distribute this repository.
- Reminder: **for learning and communication only; never use it for any illegal purpose in the real world.**
