# FM1208 / FMCOS Water-Card Security Research: A Keyless, Non-Destructive Read/Write Method via MITM Keep-Alive

> **⚠️ Disclaimer and Terms of Use (read first)**
> - This project is provided **for learning, protocol study, and authorized laboratory security research only**. All experiments were performed on lab-owned cards and a lab terminal.
> - **Any use for illegal purposes in the real world is strictly prohibited**, including but not limited to unauthorized reading, cloning, or modification of other people's access cards, campus cards, water cards, transit cards or payment cards, or attacking, bypassing, defrauding or profiting from real production systems or terminals.
> - This repository contains **no real card UIDs, random numbers, ciphertexts, balance records or other experimental data**. `<UID>`, `<RND>`, `<CE>`, `<17B>` are placeholders; all sample values are fictitious.
> - If you find a similar design issue in a real system, please practice **responsible disclosure** via the vendor or a national vulnerability database (e.g. CNVD) rather than public exploitation.
> - Using, cloning or referencing this repository means you have read and agreed to the MIT License and its Additional Terms in [LICENSE](LICENSE) (**no commercial use, no illegal use**). You are solely responsible for any consequences of misuse.

**Author**: [vysen109](https://github.com/vysen109) (ZenRiver) ｜ [简体中文 README](README.md) ｜ English

---

## 🧰 Hardware Prerequisites (important — read first)

This method requires **two Proxmark3 readers**. The reference setup uses **two Proxmark3 Easy units (AT91SAM7S512, 512 KB Flash)**, both running the **same firmware and client build**, acting in two distinct roles:

| Device | Role | Responsibility | Firmware / Client Version | Compilation / Modification Needed |
|---|---|---|---|---|
| **Proxmark3 (01) — Reader board** | Card-side reader | Placed on the genuine card; runs `hf 14a info` and `hf 14a apdu -s -k -d`: obtains `<RND>`, keeps the RF field on, reads/writes records inside the authenticated session | **iceman (RRG) master**, commit `e52cfb656` (source dated 2026-12-24); `version` prints `Iceman/master/release (git)-suspect e52cfb656`; client built from the same tree (ProxSpace2) | **No firmware/source changes** (compiled from official source, no patches); does not need `SIM_APDU` |
| **Proxmark3 (02) — Emulator board** | Terminal-side emulator | Placed on the terminal's antenna area; runs `script run waterapp_sim -u <UID> -r <RND>` to emulate the card with a Lua response table and a preset `<RND>` | **Same** iceman master `e52cfb656` firmware + same client build; includes `FLAG_SIM_APDU` (merged 2026-11-29) and `hf_14a_simapdu.lua` | **No firmware/source changes**; only add the Lua script `waterapp_sim.lua` under the client's `luascripts/` |

- **Both boards run identical firmware** (same iceman master version compiled from the same source tree with ProxSpace2 / MSYS2 + GCC, no patches). The only differences are **role, placement, and the commands/scripts invoked**: the reader board (01) uses only the stock read/write APDU commands; the emulator board (02) additionally loads the Lua responder script.
- **COM-port assignment**: both boards are the same model, so the tool identifies the reader board by USB serial hint (`PM3_READER_SERIAL_HINT`), or you can select the COM ports manually in the two GUI dropdowns.
- The client requires the MSYS2/ProxSpace2 runtime directories on `PATH` (see env var `PM3_CLIENT_PATH_PRE`).
- Flashing command (identical for both boards): `proxmark3.exe COMx --flash --unlock-bootloader --image fullimage.elf` (hold the board's button while powering on to enter the bootloader). Both boards should be 512 KB Flash variants (check with `hw version`, AT91SAM7S512).

---

## Abstract

This repository presents the methodology and implementation path of a **keyless, non-destructive MITM keep-alive attack** against FM1208/FMCOS-based water-card systems, studied strictly in an authorized lab environment.

FMCOS access control is bound to a per-session **security status** register rather than to the identity of the reader. A genuine card issues an 8-byte challenge `<RND>` via `GET CHALLENGE`; the terminal returns `<CE> = 3DES_K(<RND>)` via `EXTERNAL AUTH`; once verified, the card elevates its security status for the remainder of the RF session. The setup uses **two Proxmark3 Easy boards with the same iceman master firmware**: **Proxmark3 (01) — Reader board** holds the genuine card, keeps the RF field alive and lets the card perform all 3DES operations; **Proxmark3 (02) — Emulator board** emulates the same card toward the terminal by replaying that exact `<RND>` (via `FLAG_SIM_APDU` and a Lua response table). The script intercepts the terminal-generated `<CE>` and forwards it to the genuine card through the reader board, which then enters the authenticated state. We can subsequently read or update the 17-byte business record directly — **without knowing the key, without guessing keys, without consuming authentication retry counters, and without modifying any key, permission or application structure**.

The repository contains only the method, prerequisites, hardware/firmware versions, protocol-level steps, a record-format reversing methodology (with fictitious examples), and a GUI helper. **No real card UIDs, RND/CE values, raw traces or balance records are retained.** For learning and authorized lab research only — **commercial use and illegal use are strictly prohibited** (see the Additional Terms in [LICENSE](LICENSE)).

---

## One-Sentence Summary

A **keyless, counter-preserving, non-destructive** read/write technique: of the two Proxmark3 Easy units, the **reader board (01)** sits on the genuine card and lets the card do the cryptography, while the **emulator board (02)** sits on the terminal and talks to it; the man-in-the-middle simply forwards the terminal's real `EXTERNAL AUTH` ciphertext to the genuine card, entering a legitimate **authenticated session**. The one essential condition: **the genuine card must stay online on the reader board (01) the whole time**.

> Full method paper: [`docs/00_MITM保活方法与实现路径.md`](docs/00_MITM保活方法与实现路径.md) (Chinese; this README summarizes it in English).

---

## Why It Works Without the Key

FM1208-10 (FMCOS) grants access according to the card's internal **security status**, not according to "who is talking":

1. Security status starts at 0 (unauthenticated); `READ / UPDATE` on protected files is rejected (`6982`).
2. `GET CHALLENGE` makes the card produce an 8-byte `<RND>`; the terminal computes `<CE> = 3DES_K(<RND>)` with the shared 3DES key K and sends it back via `EXTERNAL AUTH`.
3. After successful verification, the card elevates its security status **for the rest of the RF session** — subsequent reads/writes in the same session are allowed.
4. As long as the field stays on and no DF is re-selected, the state persists. The card never verifies whether the current reader is the same terminal that authenticated.

**Exploitation point**:

- The genuine card on the **reader board (01)** first runs `GET CHALLENGE` to obtain `<RND>` and keeps the RF field on (`-k`).
- The **emulator board (02)** replays the same `<RND>` as its own `GET CHALLENGE` response and is placed on the terminal.
- The terminal sends a **genuine, correctly computed** `EXTERNAL AUTH <CE>`.
- The script forwards `<CE>` through the reader board (01) to the genuine card, which returns `9000` and elevates its security status.
- The reader board (01) then performs `READ RECORD` / `UPDATE RECORD` inside the authenticated session.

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
| 3 | After authentication, security status persists for the whole RF session; later reads/writes need no re-authentication and are not bound to a terminal identity |
| 4 | `<RND>` is generated by the **card** via `GET CHALLENGE`, and `<CE>` depends only on `<RND>` and K (so the emulator can pre-place the challenge) |
| 5 | The genuine card stays online with an uninterrupted RF field (it is the only key oracle) |
| 6 | Protected files are guarded solely by this external authentication (no extra PIN / internal auth / MAC / secure messaging) |
| 7 | The target business record format and checksum are already reversed (see `docs/02`) |

### B. Hardware

| Role | Setup | Purpose |
|---|---|---|
| **Proxmark3 (01) — Reader board** | Proxmark3 Easy (AT91SAM7S512, 512 KB), iceman master `e52cfb656` | Genuine card placed on its antenna; `hf 14a info`, `hf 14a apdu -s/-k/-d`: get `<RND>`, keep field on, read/write records |
| **Proxmark3 (02) — Emulator board** | Proxmark3 Easy (same model and flash), same iceman master `e52cfb656` | Placed on the terminal antenna area; `script run waterapp_sim -u <UID> -r <RND>` emulates the card |
| Terminal | A **lab** water dispenser / reader | Triggers one normal read cycle and emits the real `EXTERNAL AUTH` |
| Host | Windows / Linux PC with both boards attached | Runs the orchestrator (GUI or script) |
| Cables (optional) | USB extension / hub | Place the emulator board (02) on the terminal antenna area while keeping the two boards apart |

### C. Software and Firmware

| # | Requirement |
|---|---|
| 1 | Both boards run **iceman (RRG) master** firmware (`FLAG_SIM_APDU` merged 2026-11-29) and a client built from the same tree; reader board (01) needs `hf 14a apdu -s / -k / -d`; emulator board (02) needs `FLAG_SIM_APDU` and `hf_14a_simapdu.lua` |
| 2 | Emulator board (02) can run a custom Lua responder with a chosen UID and a **preset `<RND>`**: copy `tools/waterapp_sim.lua` into the client's `luascripts/` directory |
| 3 | At runtime the client's `PATH` includes `<PROXSPACE>\msys2\ucrt64\bin;<PROXSPACE>\msys2\usr\bin` (or equivalent MSYS2 runtime dirs) |
| 4 | Host has Python 3.8+ (the GUI uses standard-library tkinter only), or run the commands manually per the method paper |

### D. Reference Hardware and Firmware Environment (per board)

| Item | Proxmark3 (01) — Reader board | Proxmark3 (02) — Emulator board |
|---|---|---|
| Model | **Proxmark3 Easy** (AT91SAM7S512, 512 KB Flash) | **Proxmark3 Easy** (same model and flash) |
| Firmware | **iceman (RRG) master**, commit `e52cfb656` (source dated 2026-12-24); `version` prints `Iceman/master/release (git)-suspect e52cfb656` | **Same version** iceman master `e52cfb656` (includes `FLAG_SIM_APDU`, `hf_14a_simapdu.lua`) |
| Client | `proxmark3.exe` built from the same tree (ProxSpace2 / MSYS2 + GCC) | Same client executable as (01) |
| Build changes | **None**: official source compiled as-is, no source edits / no patches | **None**: same firmware and client; **only add the Lua script** `waterapp_sim.lua` to `luascripts/` |
| Commands used | `hf 14a info`; `hf 14a apdu -s -k -d …` (`-k` keeps the field on) | `script run waterapp_sim -u <UID> -r <RND>` (via `hf_14a_simapdu` mechanism) |
| Notes | Does not need SIM_APDU, sharing the same firmware is harmless | UID/RND passed as startup arguments; `GET CHALLENGE` returns the preset `<RND>` |

| Other items | Details |
|---|---|
| Lab card | Fudan Micro **FM1208-10** (CPU + MIFARE Classic 1K; ATQA `0004`, SAK `28`, ATS `10 78 80 90 02 20 90 00 00 00 00 00 <UID>`, FMCOS) |
| Terminal | Lab water dispenser (ISO14443-A / FMCOS `waterapp` flow; exact model not recorded; no other models tested) |
| Host | Windows x64; Python 3.8+ (tkinter stdlib) |
| Build environment | ProxSpace2 (MSYS2 + GCC); both boards compiled from the **same** iceman master source tree |

> Self-check: on reader board (01), `hf 14a apdu -s -d 00A40000023F00` returns the PSE FCI; on emulator board (02), `script run hf_14a_simapdu -h` prints help.
> Compatibility note: the iceman master client's `hf 14a apdu` supports `-s` (select), `-k` (keep field) and `-d` (APDU), and its output format matches the matching rules used by this method (see the argument table and print formats of `cmdHF14AAPDU` in the client source). The reader board (01) therefore needs no custom client.

### E. Non-Destructive Operating Discipline

1. Never guess or brute-force keys; never send a fabricated `EXTERNAL AUTH` ciphertext to the genuine card (it would consume retry counters and may lock the card);
2. Forward **only** the `<CE>` produced live by the terminal;
3. Do not modify keys, permissions or application structure; writes are limited to the business record (17 bytes, records 1/2);
4. Always read back and compare byte-for-byte after writing; cap the number of retries;
5. Leave the session cleanly after use; the card's usability is unchanged.

---

## Implementation Path (4-Step Keep-Alive Flow)

```text
┌──────────────────────────┐  ① SELECT → GET CHALLENGE → <RND> (-k keep field)  ┌──────────────┐
│ Genuine card + Proxmark3 │ ◄────────────────────────────────────────────────── │ Host program │
│ (01) Reader board        │                                                    │ (mitm_app)   │
└───────────┬──────────────┘                                                    └──────┬───────┘
            │ ④ EXTERNAL AUTH <CE> → 9000 (state elevated)                           │ ② start fake card
            │ ⑤ READ / UPDATE RECORD                                                 │   waterapp_sim -u <UID> -r <RND>
            ▼                                                                        ▼
      authenticated session                              ┌──────────────────────────────────┐
      (read / write allowed)                             │ Proxmark3 (02) Emulator board    │
                                                         │ (fake card) on terminal antenna  │
                                                         └────────────────┬─────────────────┘
                                                                          │ ③ terminal: GET CHALLENGE → same <RND>
                                                                          │             EXTERNAL AUTH <CE>
                                                                          ▼
                                                                   ┌─────────────┐
                                                                   │ Lab terminal │
                                                                   └─────────────┘
```

1. **Get the challenge and keep alive**: **reader board (01)** runs `SELECT 3F00 → SELECT 3F01 → GET CHALLENGE` to obtain `<RND>`, keeps the RF field on with `-k`; the genuine card must not move.
2. **Start the emulator**: **emulator board (02)** runs `script run waterapp_sim -u <UID> -r <RND>` and is placed on the terminal's antenna area; the Lua table answers `SELECT / GET CHALLENGE / EXTERNAL AUTH / READ / UPDATE` in order.
3. **Intercept and forward `<CE>`**: the terminal sends `EXTERNAL AUTH <CE>`; the script prints `<CE>`; the host immediately sends it through reader board (01) to the genuine card, which replies `9000`.
4. **Read/write and verify**: the genuine card is now authenticated. Reader board (01) runs `SELECT 0015 → READ RECORD`. For a write, build the new record, send `UPDATE RECORD 01`, `UPDATE RECORD 02`, then read back and compare.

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

---

## Data and Privacy Policy

- This repository contains **no** real card UIDs, `<RND>`, `<CE>`, raw traces, balance/transaction records, keys or vendor backdoor keys.
- All sample records, challenges and ciphertexts are **fictitious placeholders** (`<UID>`, `<RND>`, `<CE>`, `<17B>`).
- The 0015 data and 17-byte record in `tools/waterapp_sim.lua` are **placeholder samples**; replace them with data obtained in your own authorized environment before use.
- Public blog/article titles in the acknowledgements are cited only as sources; their content is not included here.

---

## Boundaries and Limitations

- **No cloning to blank cards**: blank FM1208 cards of the same family typically only have MF/PSE (`SELECT 3F01` → `6A82`) and no `waterapp` file system; moreover K cannot be exported, so a blank card cannot pass terminal authentication.
- **The emulator is useless alone**: without the genuine card on reader board (01), the emulator board (02) does not know K and cannot produce a valid `<CE>`.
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
    ├── mitm_app.py                            # Desktop GUI (tkinter): dual-board detection, read/write, read-back verify
    └── waterapp_sim.lua                       # Lua responder for emulator board (02); placeholder sample data
```

> Only methodology docs and tool source are kept; raw captures, records and concrete data are not published.

---

## Quick Start

### 1. Environment

- Prepare **two Proxmark3 Easy boards** (AT91SAM7S512, 512 KB); flash **the same iceman master `e52cfb656`** firmware to both, with matching client builds;
- Connect both boards to the PC (same client path if using one build);
- Copy `tools/waterapp_sim.lua` into the client's `luascripts/` directory (used by emulator board (02));
- Close any other Proxmark client/GUI occupying the serial ports.

### 2. Configure `tools/mitm_app.py`

Edit the paths at the top of the script or set the environment variables:

| Variable | Meaning |
|---|---|
| `PM3_CLIENT_EXE` / `PM3_CLIENT_CWD` | Shared `proxmark3.exe` path and working directory (same iceman master build for both boards) |
| `PM3_CLIENT_PATH_PRE` | `PATH` prefix needed by the client (MSYS2/ProxSpace2 runtime dirs) |
| `PM3_READER_SERIAL_HINT` | USB serial hint of reader board (01) to distinguish the two identical boards (falls back to enumeration order / manual COM selection if unset) |

Launch: `python tools\mitm_app.py` (Windows, Python 3.8+, stdlib only).

### 3. Placement

- **Proxmark3 (01) — Reader board**: genuine card flat and centered on its antenna, fully stationary; board connected to the PC.
- **Proxmark3 (02) — Emulator board**: placed on the terminal's card-reading area, no card on it.
- Keep the two boards apart; do not stack them.

### 4. Operation

1. Open the GUI and confirm the COM ports for **Proxmark3 (01)｜Reader board** and **Proxmark3 (02)｜Emulator board** (change manually or click Refresh if wrong).
2. Click **"① Read balance"**: UID read → reader board (01) gets `<RND>` and keeps the field → emulator board (02) starts the fake card → wait for the terminal's `EXTERNAL AUTH` (up to 60 s) → forward it to the genuine card → read the record. **Trigger one normal read cycle on the terminal during this window.**
3. Enter a target amount → click **"② Modify balance & verify by read-back"**: writes records 1/2 and reads back; success shows "写入成功 · 已回读验证".
4. Logs are written to `logs/` (ignored by `.gitignore`).

> The manual APDU command templates for stages 2–6 are in `docs/00` §4 (Chinese).

### FAQ

| Symptom | Cause / Fix |
|---|---|
| Emulator board (02) reports fake card not ready | Board is stuck in previous emulation state; press the physical button on Proxmark3 (02), wait 1 s and retry |
| No UID / no response from genuine card | Card not centered on reader board (01) antenna; adjust and retry |
| No `EXTERNAL AUTH` within 60 s | Emulator board (02) not on the terminal antenna area, or terminal did not start reading |
| Genuine card rejects `<CE>` (no `9000`) | Genuine card moved (RND session lost) or mismatched `<CE>`; retry from the read step |
| Serial port cannot be opened | Another PM3 client is occupying it; close, refresh and select the COM port manually |
| Cannot tell which COM is which board | Select manually in the dropdowns, or set `PM3_READER_SERIAL_HINT` to a serial fragment of reader board (01) and refresh |

---

## Acknowledgements

This work benefits from the following public projects and articles:

| Project | Link | What was referenced |
|---|---|---|
| **lyc8503/FM1208_scripts** + blog | <https://github.com/lyc8503/FM1208_scripts> · <https://blog.lyc8503.net/post/reverse-nju-cpu-card/> | Open research on same-type FM1208 SAK28 campus cards; **public source of the MITM/keep-alive idea**; sniff→APDU→emulation methodology; firmware emulation and `proxmark3_emulate.patch` ideas |
| **RfidResearchGroup/proxmark3** (iceman) | <https://github.com/RfidResearchGroup/proxmark3> | Firmware and client; `FLAG_SIM_APDU` (merged 2026-11-29) and `hf_14a_simapdu.lua` are the foundation of the emulator side; `doc/fmcos.md` for FMCOS commands and security status |
| **klks/fmcos-python** | <https://github.com/klks/fmcos-python> | Reference for FMCOS command, permission and file-system manuals |
| **nfcgate/nfcgate** (+ server, mitm) | <https://github.com/nfcgate/nfcgate> | Android NFC relay/MITM research framework (relay/APDU proxy ideas) |
| **gao19970120/fmcosByPn532** | <https://github.com/gao19970120/fmcosByPn532> | Low-cost PN532 + FM1208 hardware route reference |
| **wh201906/Proxmark3GUI** | <https://github.com/wh201906/Proxmark3GUI> | Proxmark3 GUI ecosystem reference |
| **kazutoiris/pm3-fudan** | <https://github.com/kazutoiris/pm3-fudan> | FM1208 / M1 backdoor research scripts reference |
| **ProxSpace2** | Community MSYS2 build environment | Compiling the iceman master firmware and client |

> All items above are public references; the method write-up, scripts, GUI and documentation in this repository were produced independently. If any attribution is inappropriate, please let us know and we will correct/remove it promptly.

---

## License

- The entire repository (code and docs) is licensed under the **MIT License with Additional Terms**: on top of MIT, **any commercial use and any illegal use are strictly prohibited** (see *Additional Terms* in [LICENSE](LICENSE)).
- If you do not agree with the Additional Terms, do not use, copy or distribute this repository.
- Reminder: **for learning and communication only; never use it for any illegal purpose in the real world.**
