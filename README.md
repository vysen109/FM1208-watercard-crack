# FM1208 / FMCOS 水卡安全研究：基于 MITM 保活的「免密钥、非破坏性」读写方法

> **⚠️ 免责与使用声明（请先阅读）**
> - 本项目**仅用于学习交流、协议研究与经授权的实验室安全研究**，研究对象为**实验室自有的实验卡片与实验终端**。
> - **严禁将本项目的任何代码、脚本、命令或方法用于现实中的非法目的**，包括但不限于：未授权读取、复制、篡改他人门禁卡、校园卡、水卡、交通卡、支付卡，或对真实生产系统、终端设备进行攻击、绕过、欺诈或牟利。
> - 本仓库**不包含任何真实卡片的 UID、随机数、密文、余额记录等具体数据**；文中 `<UID>`、`<RND>`、`<CE>`、`<17B>` 均为占位符，示例数值均为虚构。
> - 如你在真实系统中发现类似设计问题，请通过厂商、CNVD 等正当渠道进行**负责任披露**，而不是公开利用。
> - 使用、克隆或参考本仓库即视为你已阅读并同意 [LICENSE](LICENSE) 中的 MIT 条款及附加条款（**禁止商用、禁止非法用途**）；因滥用造成的一切法律责任由使用者自行承担。

**作者**：[vysen109](https://github.com/vysen109)（ZenRiver）
**文档语言**：简体中文 ｜ [English README](README_EN.md)

---

## English Abstract

This repository shares the methodology and implementation path of a **keyless, non-destructive MITM keep-alive attack** against FM1208/FMCOS-based water-card systems, studied strictly in an authorized laboratory environment.

The core idea: FMCOS binds access permissions to a per-session **security status** rather than to the identity of the reader. A genuine card produces an 8-byte challenge `<RND>` via `GET CHALLENGE`; the terminal returns `<CE> = 3DES_K(<RND>)` via `EXTERNAL AUTH`; once verified, the card elevates its security status for the rest of the RF session. Our setup uses **two Proxmark3 boards**: the old board holds the genuine card and keeps the RF field alive (it performs all 3DES operations), while the new board emulates the same card to the terminal by replaying that exact `<RND>` (via iceman's `SIM_APDU` capability and a Lua response table). The script intercepts the terminal-generated `<CE>` and forwards it to the genuine card, which enters the authenticated state. We can then read or update the 17-byte business record directly — **without knowing the key, without guessing keys, without consuming authentication retry counters, and without modifying any key or access structure**.

The repository contains only the method, prerequisites, hardware/firmware versions, protocol-level steps, a record-format reversing methodology (with fictitious examples), and a GUI helper. **No real card UIDs, random numbers, ciphertexts, or balance records are retained.** The project is for learning and authorized lab research only — **any commercial use and any illegal use are strictly prohibited** (see [LICENSE](LICENSE) Additional Terms).

---

## 一句话概括

**不破解 3DES 密钥、不消耗认证错误计数、不破坏卡片**：用两块 Proxmark3，让真卡负责"算密文"，让假卡负责"和终端对话"，中间人把终端发来的认证密文原样转交真卡，借此进入一个**已认证的合法会话**，实现读取与改写业务记录。核心条件只有一个：**真卡必须在线**。

> 方法专文见 [`docs/00_MITM保活方法与实现路径.md`](docs/00_MITM保活方法与实现路径.md)。

---

## 方法的本质：为什么可以「无需密钥」？

FM1208-10 的 FMCOS 访问控制依据是卡片内部的 **security status（安全状态寄存器）**，而**不是**"当前是谁在跟卡片通信"：

1. security status 初始为 0（未认证），对受保护文件的 `READ / UPDATE` 会被拒绝（`6982`）；
2. `GET CHALLENGE` 由卡生成 8 字节随机数 `<RND>`；终端用与卡共享的 3DES 密钥 K 计算 `<CE> = 3DES_K(<RND>)`，通过 `EXTERNAL AUTH` 发回卡片；
3. 卡片验算通过后，**本次射频会话内** security status 提升，此后同一会话的读/写都被放行；
4. 只要射频场不断、不重选 DF，安全状态就保持——它不会去验证"这次读我的是不是刚才那个终端"。

**利用点**：

- **真卡**先 `GET CHALLENGE` 得到 `<RND>` 并保持射频场（旧板 `-k`）；
- **假卡**（新板）把同一个 `<RND>` 当作自己的 `GET CHALLENGE` 应答，贴到终端前；
- 终端照常发来 `EXTERNAL AUTH <CE>`——它是终端用正确密钥现场算出的合法密文；
- 程序截获 `<CE>`，**原样转发给旧板真卡**，真卡验算成功回 `9000`，安全状态提升；
- 旧板随即在已认证会话中 `READ RECORD` / `UPDATE RECORD`。

由此得到三个性质：

| 性质 | 含义 |
|---|---|
| **免密钥** | 无需知道 K；3DES 运算由真卡芯片内部完成；程序不含任何密钥 |
| **非破坏性** | 不猜密钥、不向真卡发送自造 CE、不消耗认证错误计数、不写密钥区/权限、不改应用结构 |
| **可验证** | 只读模式零写入；写入只针对业务记录，且必须回读逐字节一致 |

---

## 实现本方法需要的必要条件

> 缺任意一条，方法都会在对应环节失败；这些是协议的客观前提，不是操作技巧问题。详细说明见 [`docs/00`](docs/00_MITM保活方法与实现路径.md)。

### A. 目标卡与终端（协议条件）

| # | 条件 |
|---|---|
| 1 | 卡片为 **FM1208 系列 CPU 卡（FMCOS）**，带 ISO14443-4 ATS，能响应 APDU（纯 MIFARE Classic 卡不适用） |
| 2 | 终端交易流程包含 `GET CHALLENGE → EXTERNAL AUTH → 读/写文件` |
| 3 | 认证通过后**安全状态在同一射频场内保持**，后续读写不再要求认证，也不与终端身份绑定 |
| 4 | 每次 `<RND>` 由**卡侧** `GET CHALLENGE` 产生，`<CE>` 仅依赖 `<RND>` 与共享密钥 K（假卡才能"预置挑战"） |
| 5 | 真卡在会话期间**持续在线且射频场不中断**（真卡是唯一的密钥运算器） |
| 6 | 受保护文件仅由该外部认证控制，无额外 PIN / 内部认证 / MAC / 通道加密 |
| 7 | 已逆向目标业务记录的格式与校验算法（见 [`docs/02`](docs/02_记录格式逆向方法.md)） |

### B. 硬件条件

| 角色 | 配置 | 作用 |
|---|---|---|
| 旧板（卡侧） | 支持 `hf 14a apdu -s / -k / -d` 的 Proxmark3 | 贴真卡：取 `<RND>`、保持场、在已认证会话中读写 |
| 新板（模拟侧） | 支持 **APDU 级卡片模拟（SIM_APDU）** 的 Proxmark3 | 贴终端：运行假卡 Lua 脚本应答 APDU |
| 终端 | 一台**实验用**水控机 / 读卡终端 | 正常触发一次读卡，产生真实的 `EXTERNAL AUTH` |
| 主机 | Windows / Linux，同时连接两块板 | 运行编排程序（GUI 或脚本） |
| 线材（可选） | USB 延长线 / 扩展坞 | 让新板贴到终端感应区，同时与旧板分开 |

### C. 软件与固件条件

| # | 条件 |
|---|---|
| 1 | 新板固件含 `FLAG_SIM_APDU`（2026-11-29 合入 iceman master）与 `hf_14a_simapdu.lua`；`proxmark3-max` 分支与旧固件没有此能力 |
| 2 | 新板可运行自定义 Lua 应答脚本，并可指定 UID 与**预置 `<RND>`**（`tools/waterapp_sim.lua`） |
| 3 | 旧板客户端支持 `hf 14a apdu -s -k -d`（`-k` 保持射频场） |
| 4 | 主机装有 Python 3.8+（GUI 仅用标准库 tkinter） |

### D. 版本快照（本方法验证时的环境）

| 项目 | 型号 / 版本 |
|---|---|
| 旧板（卡侧） | **Proxmark3 Max**（USB `VID:PID = 9AC4:4B8F`）；固件分支 `rfidreadermaker/proxmark3-max`，构建日期 **2024-11-27**；客户端 `PM3MaxGUI_260415` 的 `proxmark3.exe`（有 `hf 14a apdu/sniff`，**无** `hf fmcos`、**无** `SIM_APDU`） |
| 新板（模拟侧） | **Proxmark3 Easy**（AT91SAM7S512，512 KB Flash）；预刷 iceman 固件（bootrom v4.21611）；最终运行**自编译** `RfidResearchGroup/proxmark3` master 固件（源码 2026-12-24，commit `e52cfb656`，`version` 显示 `Iceman/master/release (git)-suspect e52cfb656`）；客户端同源编译；带 `FLAG_SIM_APDU`、`hf_14a_simapdu.lua` |
| 实验卡 | 复旦微 **FM1208-10**（CPU + MIFARE Classic 1K，ATQA `0004`，SAK `28`，ATS `10 78 80 90 02 20 90 00 00 00 00 00 <UID>`，FMCOS 文件系统） |
| 终端 | 实验室水控机（ISO14443-A / FMCOS `waterapp` 流程；具体型号未记录，未测试其他机型） |
| 主机 | Windows x64；Python 3.8+（标准库 tkinter） |
| 编译环境（新板） | ProxSpace2（MSYS2 + GCC），免改源码 |

> 自检：新板 `script run hf_14a_simapdu -h` 能出帮助；旧板 `hf 14a apdu -s -d 00A40000023F00` 能返回 PSE FCI。

### E. 「非破坏性」操作纪律

1. **不猜密钥、不暴力**：绝不向真卡发送盲目/自造的 `EXTERNAL AUTH` 密文，避免消耗错误计数导致锁卡；
2. **只转发终端现场产生的 `<CE>`**；
3. **不修改密钥、权限、应用结构**；写入仅限业务记录（17 字节，记录 1/2）；
4. 写入后**必须回读逐字节比对**；失败重试有上限；
5. 实验结束即退出会话，不改变卡片原有可用性。

---

## 实现路径（4 步保活流程）

```text
┌──────────────┐   ① SELECT → GET CHALLENGE → <RND>（-k 保持场）     ┌──────────────┐
│ 真卡 + 旧板  │ ◄────────────────────────────────────────────────── │  主机程序     │
│ （卡侧/运算）│                                                     │ (mitm_app)   │
└──────┬───────┘                                                     └──────┬───────┘
       │ ④ EXTERNAL AUTH <CE> → 9000（安全状态提升）                         │ ② 启动假卡
       │ ⑤ READ / UPDATE RECORD                                         │  waterapp_sim -u <UID> -r <RND>
       ▼                                                                 ▼
   已认证会话（可读写）                                    ┌──────────────────────────┐
                                                          │ 新板（假卡）贴终端感应区  │
                                                          └────────────┬─────────────┘
                                                                       │ ③ 终端：GET CHALLENGE → 同一 <RND>
                                                                       │      EXTERNAL AUTH <CE>
                                                                       ▼
                                                                 ┌─────────────┐
                                                                 │ 实验水控机   │
                                                                 └─────────────┘
```

1. **取挑战并保活**：旧板 `SELECT 3F00 → SELECT 3F01 → GET CHALLENGE` 得到 `<RND>`，`-k` 保持射频场，真卡全程不动；
2. **假卡就绪**：新板 `script run waterapp_sim -u <UID> -r <RND>`，贴到终端感应区；脚本按终端交互顺序应答 `SELECT / GET CHALLENGE / EXTERNAL AUTH / READ / UPDATE`；
3. **截获并回填 CE**：终端发出 `EXTERNAL AUTH <CE>` → 程序截获后立即经旧板发给真卡 → 真卡回 `9000`；
4. **读写并验证**：真卡已认证，旧板执行 `SELECT 0015 → READ RECORD`；如需修改则构造新记录 → `UPDATE RECORD 01` → `UPDATE RECORD 02` → 回读比对。

### 17 字节业务记录格式（本案例）

| 偏移 | 长度 | 含义 |
|---|---|---|
| 0–3 | 4 | 余额，u32 小端，单位 0.01 元 |
| 4–7 | 4 | 累计，u32 小端 |
| 8–10 | 3 | 日期，BCD `YY-MM-DD` |
| 11–13 | 3 | 时间，BCD `HH:MM:SS` |
| 14–15 | 2 | 序号，u16 小端（每次写入 +1） |
| 16 | 1 | 校验和 = 前 16 字节累加取低 8 位 |

改写规则：`累计 = max(0, 合计 − 目标余额)`、时间取当前、序号 +1、校验和重算；记录 1 与记录 2 写同一份。**逆推方法与虚构示例见 [`docs/02`](docs/02_记录格式逆向方法.md)。**

### 实验验证（脱敏）

在授权的实验室环境中，对多张实验卡完成只读验证与记录写入验证：`EXTERNAL AUTH → 9000`、`UPDATE RECORD 1/2 → 9000`、回读与写入一致。**具体 UID、随机数、密文、余额与记录数据不在本仓库公开。**

---

## 数据与隐私政策

- 本仓库**不包含**任何真实卡片 UID、`<RND>`、`<CE>`、原始抓包、余额/流水记录、密钥或后门密钥；
- 所有示例记录与挑战/密文均为**虚构占位**（`<UID>`、`<RND>`、`<CE>`、`<17B>`）；
- `tools/waterapp_sim.lua` 中的 0015 数据与 17 字节记录样本均为**占位示例**，使用前请替换为你自己在授权环境中获得的数据；
- 致谢中出现的公开博客/文章标题仅用于引用来源，不代表本仓库包含其内容。

---

## 边界与不能做的事

- **不能克隆到空白卡**：同系列空白 FM1208 通常只有 MF/PSE（`SELECT 3F01` 返回 `6A82`），没有 `waterapp` 文件系统；且 3DES 密钥 K 不可导出，白卡无法通过终端认证。
- **假卡单独不能使用**：离开真卡，假卡不知道 K，无法产生合法 `<CE>`。
- **不是密钥破解**：本方法绕过"知道密钥"这一步，而不是拿到了密钥；密钥本身仍未可知。
- **依赖终端配合**：必须让终端正常发起一次读卡认证（程序默认等待 60 秒）；不适用于不产生 `GET CHALLENGE/EXTERNAL AUTH` 的流程。
- **不是通用绕过**：仅对满足上述必要条件的 FMCOS 流程有效；换机型/换流程需重新嗅探确认。

---

## 仓库结构

```text
.
├── README.md                                  # 中文主文档：方法、条件、版本、步骤
├── README_EN.md                               # English README
├── LICENSE                                    # MIT + 附加条款（禁止商用 / 禁止非法用途）
├── docs/
│   ├── 00_MITM保活方法与实现路径.md             # 方法专文：原理、前置条件、7 个阶段、失败模式
│   ├── 01_协议嗅探与文件结构分析方法.md         # 嗅探、只读探测、认证机制判断
│   └── 02_记录格式逆向方法.md                  # 对照差分法、字段/校验推断、虚构示例
└── tools/
    ├── mitm_app.py                            # 桌面 GUI（tkinter）：双板识别、读余额/写记录、回读验证
    └── waterapp_sim.lua                       # Proxmark3 假卡 Lua 应答脚本（占位示例数据）
```

> 本仓库仅保留方法文档与工具源码；原始实验报告、抓包与具体数据均不公开。

---

## 快速开始（复现方法）

### 1. 环境准备

- 旧板（Proxmark3 Max + proxmark3-max 2024-11-27 客户端）、新板（Proxmark3 Easy + iceman master `e52cfb656`，含 `FLAG_SIM_APDU`）分别插到电脑；
- 将 `tools/waterapp_sim.lua` 复制到新板客户端的 `luascripts/` 目录；
- 关闭其他占用串口的 Proxmark 客户端/GUI。

### 2. 配置 `tools/mitm_app.py`

首次使用需按本机实际路径修改脚本顶部配置（或设置同名环境变量）：

| 环境变量 | 含义 |
|---|---|
| `PM3_OLD_EXE` / `PM3_OLD_CWD` | 旧板 `proxmark3.exe` 路径与工作目录 |
| `PM3_NEW_EXE` / `PM3_NEW_CWD` | 新板 `proxmark3.exe` 路径与工作目录 |
| `PM3_NEW_PATH_PRE` | 新板客户端所需 `PATH` 前缀（MSYS2 运行库目录） |
| `PM3_OLD_SERIAL_HINT` | 旧板 USB 序列号特征，用于自动区分两块板（不填则按枚举顺序） |

启动：`python tools\mitm_app.py`（Windows，Python 3.8+，仅标准库）。

### 3. 摆放

- **旧板**：真卡平放在天线正中、贴紧不动；旧板接电脑；
- **新板**：放在终端感应区上，板上不放卡；
- 两块板隔开，不要叠放。

### 4. 操作

1. 打开 GUI，确认顶部「旧板（卡侧）/ 新板（模拟侧）」对应的 COM 口（不对可手动改，点「刷新设备」）；
2. 点 **「① 读取余额」** → 自动完成：读 UID → 旧板取 `<RND>` 保持场 → 新板起假卡 → 等终端 `EXTERNAL AUTH` → 回填真卡 → 读记录；**期间让终端正常触发一次读卡**（最长等 60 秒）；
3. 输入目标金额 → 点 **「② 修改余额并回读验证」** → 自动写入记录 1/2 并回读，状态显示「写入成功 · 已回读验证」即完成；
4. 日志与结果保存在 `logs/`（已被 `.gitignore` 忽略）。

> 纯命令行流程（阶段 2–6 的 APDU 命令模板与伪代码）见 [`docs/00`](docs/00_MITM保活方法与实现路径.md) §4。

### 常见问题

| 现象 | 原因与处理 |
|---|---|
| 新板提示假卡未就绪 | 新板停在上次模拟态，按一下新板物理按钮，等 1 秒重试 |
| 读不到 UID / 真卡无应答 | 真卡未贴紧旧板天线；摆正重试 |
| 60 秒没等到 `EXTERNAL AUTH` | 新板未贴到终端感应区，或终端未触发读卡 |
| 真卡拒绝 `<CE>`（无 `9000`） | 卡被移动导致会话失效，或 `<CE>` 不匹配；重新点读取 |
| 串口打不开 | 被其他 PM3 客户端占用；关闭后点刷新并手动选 COM |

---

## 致谢与参考（GitHub 上的先行工作）

本项目的思路与工具链受益于以下公开项目/文章（均为公开仓库或博客），在此致谢：

| 项目 | 链接 | 借鉴 / 参考内容 |
|---|---|---|
| **lyc8503/FM1208_scripts** 及博客 | <https://github.com/lyc8503/FM1208_scripts> · <https://blog.lyc8503.net/post/reverse-nju-cpu-card/> | 同型 FM1208 SAK28 校园卡的开源研究；**MITM/保活思路的最早公开来源**；嗅探→APDU→模拟的方法论；曾参考其 `proxmark3_emulate.patch` 路线，最终改用 iceman 原生 `simapdu` |
| **RfidResearchGroup/proxmark3**（iceman） | <https://github.com/RfidResearchGroup/proxmark3> | 固件与客户端；2026-11-29 合入的 `FLAG_SIM_APDU` 与 `hf_14a_simapdu.lua` 是假卡侧基石；`doc/fmcos.md` 的 FMCOS 命令与安全状态说明 |
| **klks/fmcos-python** | <https://github.com/klks/fmcos-python> | FMCOS 命令、权限、文件系统的中文手册资料参考 |
| **nfcgate/nfcgate**（+ server、mitm） | <https://github.com/nfcgate/nfcgate> | Android NFC 中继/MITM 研究框架，用于早期手机侧保活方案的可行性调研 |
| **gao19970120/fmcosByPn532** | <https://github.com/gao19970120/fmcosByPn532> | PN532 读 FM1208 的低成本硬件路线参考 |
| **wh201906/Proxmark3GUI** | <https://github.com/wh201906/Proxmark3GUI> | Proxmark3 GUI 生态参考 |
| **kazutoiris/pm3-fudan** | <https://github.com/kazutoiris/pm3-fudan> | FM1208 / M1 后门研究脚本参考（仅作了解） |
| **ProxSpace2** | 社区维护的 MSYS2 构建环境 | 新板自编译 iceman master 固件与客户端 |

> 以上均为参考与借鉴的公开工作；本仓库中的方法整理、脚本、GUI 与文档为独立完成（若引用或署名有不当之处，请指出，我们会立即修正/移除）。

---

## License

- 本仓库整体（代码与文档）采用 **MIT License + 附加条款**：在 MIT 许可基础上，**禁止任何商业用途、禁止任何非法用途**（详见 [LICENSE](LICENSE) 中的 *Additional Terms / 附加条款*）。
- 如不同意附加条款，请勿使用、复制或传播本仓库。
- 再次提醒：**仅供学习交流，不得用于现实中任何非法目的。**
