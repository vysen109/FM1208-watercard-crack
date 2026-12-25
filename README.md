# FM1208 / FMCOS 水卡安全研究：基于 MITM 保活的「免密钥、非破坏性」读写方法

> **⚠️ 免责与使用声明（请先阅读）**
> - 本项目**仅用于学习交流、协议研究与经授权的实验室安全研究**，研究对象为**实验室自有的实验卡片与实验终端**。
> - **严禁将本项目的任何代码、脚本、命令或方法用于现实中的非法目的**，包括但不限于：未授权读取、复制、篡改他人门禁卡、校园卡、水卡、交通卡、支付卡，或对真实生产系统、终端设备进行攻击、绕过、欺诈或牟利。
> - 本仓库**不包含任何真实卡片的 UID、随机数、密文、余额记录等具体数据**；文中 `<UID>`、`<RND>`、`<CE>`、`<17B>` 均为占位符，示例数值均为虚构。
> - 如你在真实系统中发现类似设计问题，请通过厂商、CNVD 等正当渠道进行**负责任披露**，而不是公开利用。
> - 使用、克隆或参考本仓库即视为你已阅读并同意 [LICENSE](LICENSE) 中的 MIT 条款及附加条款（**禁止商用、禁止非法用途**）；因滥用造成的一切法律责任由使用者自行承担。

**作者**：[vysen109](https://github.com/vysen109)（ZenRiver） ｜ **文档语言**：简体中文 ｜ [English README](README_EN.md)

---

## 🧰 硬件前置要求（重要，先看）

本方法需要 **两台 Proxmark3 读卡器**。参考配置为 **两台同型号 Proxmark3 Easy（AT91SAM7S512，512 KB Flash）**，两台均使用**同一份固件与客户端**，分别承担「读取板」与「模拟板」两种角色：

| 设备 | 角色 | 负责内容 | 固件 / 客户端版本 | 需要做的编译 / 修改 |
|---|---|---|---|---|
| **Proxmark3 (01)｜读取板** | 卡侧读取（Reader board） | 贴近真卡；运行 `hf 14a info`、`hf 14a apdu -s -k -d`：取 `<RND>`、保持射频场、在已认证会话中读取/写入记录 | **iceman（RRG）master**，commit `e52cfb656`（源码 2026-12-24），`version` 显示 `Iceman/master/release (git)-suspect e52cfb656`；客户端同源编译（ProxSpace2） | **固件/源码零修改**（官方源码直接编译）；不需要 `SIM_APDU` 能力 |
| **Proxmark3 (02)｜模拟板** | 终端侧模拟（Emulator board） | 贴近终端感应区；运行 `script run waterapp_sim -u <UID> -r <RND>`，以 Lua 应答表冒充卡片与终端交互、预置 `<RND>` | **同一份** iceman master `e52cfb656` 固件与同源客户端；含 `FLAG_SIM_APDU`（2026-11-29 合入）与 `hf_14a_simapdu.lua` | **固件/源码零修改**；仅在客户端 `luascripts/` 目录放入 `waterapp_sim.lua` 脚本 |

- **两块板固件完全相同**（同版本 iceman master，经 ProxSpace2 / MSYS2 + GCC 编译同一棵源码树，无 patch），差别只在**角色、摆放与调用的命令/脚本**：读取板 (01) 只用官方读写 APDU 命令；模拟板 (02) 额外加载 Lua 应答脚本。
- **串口区分**：两台板同型号，程序按 USB 序列号识别读取板（可用 `PM3_READER_SERIAL_HINT` 指定），或在界面两个下拉框中手动选择 COM 口。
- 客户端运行时需要 MSYS2/ProxSpace2 的运行库目录在 `PATH` 中（见下方环境变量 `PM3_CLIENT_PATH_PRE`）。
- 刷机命令（两块板相同）：`proxmark3.exe COMx --flash --unlock-bootloader --image fullimage.elf`（按板上按钮上电进入 bootloader）。两板均应确认为 512 KB Flash 版本（`hw version` 可见 AT91SAM7S512）。

---

## English Abstract

This repository shares the methodology and implementation path of a **keyless, non-destructive MITM keep-alive attack** against FM1208/FMCOS-based water-card systems, for authorized laboratory security research and learning only.

The core idea: FMCOS binds access permissions to a per-session **security status** rather than to the identity of the reader. A genuine card produces an 8-byte challenge `<RND>` via `GET CHALLENGE`; the terminal returns `<CE> = 3DES_K(<RND>)` via `EXTERNAL AUTH`; once verified, the card elevates its security status for the rest of the RF session. Our setup uses **two Proxmark3 Easy boards with the same iceman master firmware**: **Proxmark3 (01)｜Reader board** holds the genuine card, keeps the RF field alive and performs all 3DES operations inside the card; **Proxmark3 (02)｜Emulator board** emulates the same card toward the terminal by replaying that exact `<RND>` (using `FLAG_SIM_APDU` and a Lua response table). The script intercepts the terminal-generated `<CE>` and forwards it to the genuine card via the reader board, which then enters the authenticated state. We can subsequently read or update the 17-byte business record directly — **without knowing the key, without guessing keys, without consuming authentication retry counters, and without modifying any key, permission or application structure**.

The repository contains only the method, prerequisites, hardware/firmware versions, protocol-level steps, a record-format reversing methodology (with fictitious examples), and a GUI helper. **No real card UIDs, random numbers, ciphertexts, or balance records are retained.** The project is for learning and authorized lab research only — **any commercial use and any illegal use are strictly prohibited** (see [LICENSE](LICENSE) Additional Terms).

---

## 一句话概括

**不破解 3DES 密钥、不消耗认证错误计数、不破坏卡片**：两台 Proxmark3 Easy 中，**读取板 (01)** 贴着真卡负责让真卡"算密文"，**模拟板 (02)** 贴着终端负责"和终端对话"，中间人把终端发来的认证密文原样转交真卡，借此进入一个**已认证的合法会话**，实现读取与改写业务记录。核心条件只有一个：**真卡必须一直在读取板 (01) 上保持在线**。

> 方法专文见 [`docs/00_MITM保活方法与实现路径.md`](docs/00_MITM保活方法与实现路径.md)。

---

## 方法的本质：为什么可以「无需密钥」？

FM1208-10 的 FMCOS 访问控制依据是卡片内部的 **security status（安全状态寄存器）**，而**不是**"当前是谁在跟卡片通信"：

1. security status 初始为 0（未认证），对受保护文件的 `READ / UPDATE` 会被拒绝（`6982`）；
2. `GET CHALLENGE` 由卡生成 8 字节随机数 `<RND>`；终端用与卡共享的 3DES 密钥 K 计算 `<CE> = 3DES_K(<RND>)`，通过 `EXTERNAL AUTH` 发回卡片；
3. 卡片验算通过后，**本次射频会话内** security status 提升，此后同一会话的读/写都被放行；
4. 只要射频场不断、不重选 DF，安全状态就保持——它不会去验证"这次读我的是不是刚才那个终端"。

**利用点**：

- **读取板 (01) 上的真卡**先 `GET CHALLENGE` 得到 `<RND>` 并保持射频场（`-k`）；
- **模拟板 (02)** 把同一个 `<RND>` 当作自己的 `GET CHALLENGE` 应答，贴到终端前；
- 终端照常发来 `EXTERNAL AUTH <CE>`——它是终端用正确密钥现场算出的合法密文；
- 程序截获 `<CE>`，**经读取板 (01) 原样转发给真卡**，真卡验算成功回 `9000`，安全状态提升；
- 读取板 (01) 随即在已认证会话中 `READ RECORD` / `UPDATE RECORD`。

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
| 4 | 每次 `<RND>` 由**卡侧** `GET CHALLENGE` 产生，`<CE>` 仅依赖 `<RND>` 与共享密钥 K（模拟板才能"预置挑战"） |
| 5 | 真卡在会话期间**持续在线且射频场不中断**（真卡是唯一的密钥运算器） |
| 6 | 受保护文件仅由该外部认证控制，无额外 PIN / 内部认证 / MAC / 通道加密 |
| 7 | 已掌握目标业务记录的格式与校验算法（逆向方法见 [`docs/02`](docs/02_记录格式逆向方法.md)） |

### B. 硬件条件

| 角色 | 配置 | 作用 |
|---|---|---|
| **Proxmark3 (01)｜读取板** | Proxmark3 Easy（AT91SAM7S512，512 KB），iceman master `e52cfb656` | 真卡置于其天线；`hf 14a info`、`hf 14a apdu -s/-k/-d`：取 `<RND>`、保持场、读写记录 |
| **Proxmark3 (02)｜模拟板** | Proxmark3 Easy（同型号同 Flash），同一份 iceman master `e52cfb656` | 贴终端感应区；`script run waterapp_sim -u <UID> -r <RND>` 冒充卡片应答 |
| 终端 | 一台**实验用**水控机 / 读卡终端 | 正常触发一次读卡，产生真实的 `EXTERNAL AUTH` |
| 主机 | Windows / Linux，同时连接两块板 | 运行编排程序（GUI 或脚本） |
| 线材（可选） | USB 延长线 / 扩展坞 | 让模拟板 (02) 贴到终端感应区，同时与读取板 (01) 分开 |

### C. 软件与固件条件

| # | 条件 |
|---|---|
| 1 | 两块板均刷 **iceman（RRG）master** 固件（`FLAG_SIM_APDU` 于 2026-11-29 合入）与同源编译客户端；读取板 (01) 需要 `hf 14a apdu -s / -k / -d`，模拟板 (02) 需要 `FLAG_SIM_APDU` 与 `hf_14a_simapdu.lua` |
| 2 | 模拟板 (02) 可运行自定义 Lua 应答脚本并指定 UID 与**预置 `<RND>`**：把 `tools/waterapp_sim.lua` 放入客户端 `luascripts/` 目录 |
| 3 | 客户端运行时 `PATH` 包含 `<PROXSPACE>\msys2\ucrt64\bin;<PROXSPACE>\msys2\usr\bin`（或等效的 MSYS2 运行库目录） |
| 4 | 主机装有 Python 3.8+（GUI 仅用标准库 tkinter），或按方法手工执行命令 |

### D. 参考硬件与固件环境（两块板逐项说明）

| 项目 | Proxmark3 (01)｜读取板 | Proxmark3 (02)｜模拟板 |
|---|---|---|
| 型号 | **Proxmark3 Easy**（AT91SAM7S512，512 KB Flash） | **Proxmark3 Easy**（同型号、同 Flash） |
| 固件 | **iceman（RRG）master**，commit `e52cfb656`（源码日期 2026-12-24）；`version` 输出 `Iceman/master/release (git)-suspect e52cfb656` | **同一版本** iceman master `e52cfb656`（含 `FLAG_SIM_APDU`、`hf_14a_simapdu.lua`） |
| 客户端 | 同源编译的 `proxmark3.exe`（ProxSpace2 / MSYS2 + GCC） | 与 (01) 相同的客户端可执行文件 |
| 编译修改 | **无**：官方源码直接编译，不改任何源文件 / 不打 patch | **无**：同一份固件与客户端；**只新增 Lua 脚本** `waterapp_sim.lua` 放入 `luascripts/` |
| 使用命令 | `hf 14a info`；`hf 14a apdu -s -k -d …`（`-k` 保持射频场） | `script run waterapp_sim -u <UID> -r <RND>`（调用 `hf_14a_simapdu` 机制） |
| 说明 | 不需要 SIM_APDU，但共用同一份固件不影响 | 假卡脚本的 UID/RND 由启动参数传入；`GET CHALLENGE` 返回指定 `<RND>` |

| 其它项 | 说明 |
|---|---|
| 实验卡 | 复旦微 **FM1208-10**（CPU + MIFARE Classic 1K，ATQA `0004`，SAK `28`，ATS `10 78 80 90 02 20 90 00 00 00 00 00 <UID>`，FMCOS 文件系统） |
| 终端 | 实验室水控机（ISO14443-A / FMCOS `waterapp` 流程；具体型号未记录，未测试其他机型） |
| 主机 | Windows x64；Python 3.8+（标准库 tkinter） |
| 编译环境 | ProxSpace2（MSYS2 + GCC），两块板编译**同一棵** iceman master 源码树 |

> 自检：读取板 (01) 上 `hf 14a apdu -s -d 00A40000023F00` 能返回 PSE FCI；模拟板 (02) 上 `script run hf_14a_simapdu -h` 能出帮助。
> 兼容性说明：iceman master 客户端的 `hf 14a apdu` 支持 `-s`（选卡）、`-k`（保持场）、`-d`（APDU），输出格式与本方法中的匹配规则一致（见客户端源码 `cmdHF14AAPDU` 的参数表与打印格式），因此读取板 (01) 无需任何定制客户端。

### E. 「非破坏性」操作纪律

1. **不猜密钥、不暴力**：绝不向真卡发送盲目/自造的 `EXTERNAL AUTH` 密文，避免消耗错误计数导致锁卡；
2. **只转发终端现场产生的 `<CE>`**；
3. **不修改密钥、权限、应用结构**；写入仅限业务记录（17 字节，记录 1/2）；
4. 写入后**必须回读逐字节比对**；失败重试有上限；
5. 操作结束即退出会话，不改变卡片原有可用性。

---

## 实现路径（4 步保活流程）

```text
┌──────────────────────────┐  ① SELECT → GET CHALLENGE → <RND>（-k 保持场）  ┌──────────────┐
│ 真卡 + Proxmark3 (01)     │ ◄───────────────────────────────────────────── │  主机程序     │
│ 读取板（卡侧 / 密钥运算）  │                                                │ (mitm_app)   │
└───────────┬──────────────┘                                                └──────┬───────┘
            │ ④ EXTERNAL AUTH <CE> → 9000（安全状态提升）                          │ ② 启动假卡
            │ ⑤ READ / UPDATE RECORD                                            │  waterapp_sim -u <UID> -r <RND>
            ▼                                                                   ▼
      已认证会话（可读写）                              ┌──────────────────────────────────┐
                                                        │ Proxmark3 (02) 模拟板（假卡）      │
                                                        │ 放在终端感应区上                  │
                                                        └────────────────┬─────────────────┘
                                                                         │ ③ 终端：GET CHALLENGE → 同一 <RND>
                                                                         │         EXTERNAL AUTH <CE>
                                                                         ▼
                                                                  ┌─────────────┐
                                                                  │ 实验水控机   │
                                                                  └─────────────┘
```

1. **取挑战并保活**：**读取板 (01)** 执行 `SELECT 3F00 → SELECT 3F01 → GET CHALLENGE` 得到 `<RND>`，`-k` 保持射频场，真卡全程不动；
2. **模拟板就绪**：**模拟板 (02)** 执行 `script run waterapp_sim -u <UID> -r <RND>`，贴到终端感应区；脚本按终端交互顺序应答 `SELECT / GET CHALLENGE / EXTERNAL AUTH / READ / UPDATE`；
3. **截获并回填 CE**：终端发出 `EXTERNAL AUTH <CE>` → 程序截获后立即经读取板 (01) 发给真卡 → 真卡回 `9000`；
4. **读写并验证**：真卡已认证，读取板 (01) 执行 `SELECT 0015 → READ RECORD`；如需修改则构造新记录 → `UPDATE RECORD 01` → `UPDATE RECORD 02` → 回读比对。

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

---

## 数据与隐私政策

- 本仓库**不包含**任何真实卡片 UID、`<RND>`、`<CE>`、原始抓包、余额/流水记录、密钥或后门密钥；
- 所有示例记录与挑战/密文均为**虚构占位**（`<UID>`、`<RND>`、`<CE>`、`<17B>`）；
- `tools/waterapp_sim.lua` 中的 0015 数据与 17 字节记录样本均为**占位示例**，使用前请替换为你自己在授权环境中获得的数据；
- 致谢中出现的公开博客/文章标题仅用于引用来源，不代表本仓库包含其内容。

---

## 边界与不能做的事

- **不能克隆到空白卡**：同系列空白 FM1208 通常只有 MF/PSE（`SELECT 3F01` 返回 `6A82`），没有 `waterapp` 文件系统；且 3DES 密钥 K 不可导出，白卡无法通过终端认证。
- **假卡单独不能使用**：模拟板 (02) 离开真卡与读取板 (01) 后，不知道 K，无法产生合法 `<CE>`。
- **不是密钥破解**：本方法绕过"知道密钥"这一步，而不是拿到了密钥；密钥本身仍未可知。
- **依赖终端配合**：必须让终端正常发起一次读卡认证（程序默认等待 60 秒）；不适用于不产生 `GET CHALLENGE/EXTERNAL AUTH` 的流程。
- **不是通用绕过**：仅对满足上述必要条件的 FMCOS 流程有效；换机型/换流程需重新嗅探确认。

---

## 仓库结构

```text
.
├── README.md                                  # 中文主文档：硬件要求、方法、条件、步骤
├── README_EN.md                               # English README
├── LICENSE                                    # MIT + 附加条款（禁止商用 / 禁止非法用途）
├── docs/
│   ├── 00_MITM保活方法与实现路径.md             # 方法专文：原理、前置条件、7 个阶段、失败模式
│   ├── 01_协议嗅探与文件结构分析方法.md         # 嗅探、只读探测、认证机制判断
│   └── 02_记录格式逆向方法.md                  # 对照差分法、字段/校验推断、虚构示例
└── tools/
    ├── mitm_app.py                            # 桌面 GUI（tkinter）：双板识别、读余额/写记录、回读验证
    └── waterapp_sim.lua                       # 模拟板 (02) 使用的 Lua 应答脚本（占位示例数据）
```

> 本仓库仅保留方法文档与工具源码；实验抓包、记录与具体数据均不公开。

---

## 快速开始（复现方法）

### 1. 环境准备

- 准备 **两台 Proxmark3 Easy**（AT91SAM7S512，512 KB），分别刷入**同一份 iceman master `e52cfb656`** 固件（同源客户端配套）；
- 两台板分别插到电脑（若用同一份编译产物，客户端路径相同）；
- 将 `tools/waterapp_sim.lua` 复制到客户端 `luascripts/` 目录（模拟板 (02) 使用）；
- 关闭其他占用串口的 Proxmark 客户端/GUI。

### 2. 配置 `tools/mitm_app.py`

首次使用需按本机实际路径修改脚本顶部配置（或设置同名环境变量）：

| 环境变量 | 含义 |
|---|---|
| `PM3_CLIENT_EXE` / `PM3_CLIENT_CWD` | 两块板共用的 `proxmark3.exe` 路径与工作目录（iceman master 同源编译） |
| `PM3_CLIENT_PATH_PRE` | 客户端运行所需 `PATH` 前缀（MSYS2/ProxSpace2 运行库目录） |
| `PM3_READER_SERIAL_HINT` | 读取板 (01) 的 USB 序列号特征（区分两块同型号板；不填则按枚举顺序兜底，也可在界面手动选 COM） |

启动：`python tools\mitm_app.py`（Windows，Python 3.8+，仅标准库）。

### 3. 摆放

- **Proxmark3 (01)｜读取板**：真卡平放在其天线正中、贴紧不动；板子接电脑；
- **Proxmark3 (02)｜模拟板**：放在终端（水控机）读卡感应区上，板上不放卡；
- 两块板隔开，不要叠放。

### 4. 操作

1. 打开 GUI，确认顶部「**Proxmark3 (01)｜读取板**」与「**Proxmark3 (02)｜模拟板**」对应的 COM 口（不对可手动改，点「刷新设备」）；
2. 点 **「① 读取余额」** → 自动完成：读 UID → 读取板 (01) 取 `<RND>` 保持场 → 模拟板 (02) 起假卡 → 等终端 `EXTERNAL AUTH` → 回填真卡 → 读记录；**期间让终端正常触发一次读卡**（最长等 60 秒）；
3. 输入目标金额 → 点 **「② 修改余额并回读验证」** → 自动写入记录 1/2 并回读，状态显示「写入成功 · 已回读验证」即完成；
4. 日志与结果保存在 `logs/`（已被 `.gitignore` 忽略）。

> 纯命令行流程（阶段 2–6 的 APDU 命令模板与伪代码）见 [`docs/00`](docs/00_MITM保活方法与实现路径.md) §4。

### 常见问题

| 现象 | 原因与处理 |
|---|---|
| 模拟板 (02) 提示假卡未就绪 | 模拟板停在上次模拟态，按一下 Proxmark3 (02) 上的物理按钮，等 1 秒重试 |
| 读不到 UID / 真卡无应答 | 真卡未贴紧读取板 (01) 天线；摆正重试 |
| 60 秒没等到 `EXTERNAL AUTH` | 模拟板 (02) 未贴到终端感应区，或终端未触发读卡 |
| 真卡拒绝 `<CE>`（无 `9000`） | 真卡被移动导致会话失效，或 `<CE>` 不匹配；重新点读取 |
| 串口打不开 | 被其他 PM3 客户端占用；关闭后点刷新并手动选 COM |
| 两块板 COM 分不清 | 在界面下拉框手动指定；或把 `PM3_READER_SERIAL_HINT` 设为读取板 (01) 的序列号片段后刷新 |

---

## 致谢与参考（GitHub 上的先行工作）

本项目的思路与工具链受益于以下公开项目/文章（均为公开仓库或博客），在此致谢：

| 项目 | 链接 | 借鉴 / 参考内容 |
|---|---|---|
| **lyc8503/FM1208_scripts** 及博客 | <https://github.com/lyc8503/FM1208_scripts> · <https://blog.lyc8503.net/post/reverse-nju-cpu-card/> | 同型 FM1208 SAK28 校园卡的开源研究；**MITM/保活思路的公开来源**；嗅探→APDU→模拟的方法论；固件模拟与 `proxmark3_emulate.patch` 思路参考 |
| **RfidResearchGroup/proxmark3**（iceman） | <https://github.com/RfidResearchGroup/proxmark3> | 固件与客户端；2026-11-29 合入的 `FLAG_SIM_APDU` 与 `hf_14a_simapdu.lua` 是模拟板侧的基石；`doc/fmcos.md` 的 FMCOS 命令与安全状态说明 |
| **klks/fmcos-python** | <https://github.com/klks/fmcos-python> | FMCOS 命令、权限、文件系统的中文手册资料参考 |
| **nfcgate/nfcgate**（+ server、mitm） | <https://github.com/nfcgate/nfcgate> | Android NFC 中继/MITM 研究框架（中继/APDU 代理思路参考） |
| **gao19970120/fmcosByPn532** | <https://github.com/gao19970120/fmcosByPn532> | PN532 读 FM1208 的低成本硬件路线参考 |
| **wh201906/Proxmark3GUI** | <https://github.com/wh201906/Proxmark3GUI> | Proxmark3 GUI 生态参考 |
| **kazutoiris/pm3-fudan** | <https://github.com/kazutoiris/pm3-fudan> | FM1208 / M1 后门研究脚本参考 |
| **ProxSpace2** | 社区维护的 MSYS2 构建环境 | 编译 iceman master 固件与客户端 |

> 以上均为参考与借鉴的公开工作；本仓库中的方法整理、脚本、GUI 与文档为独立完成（若引用或署名有不当之处，请指出，我们会立即修正/移除）。

---

## License

- 本仓库整体（代码与文档）采用 **MIT License + 附加条款**：在 MIT 许可基础上，**禁止任何商业用途、禁止任何非法用途**（详见 [LICENSE](LICENSE) 中的 *Additional Terms / 附加条款*）。
- 如不同意附加条款，请勿使用、复制或传播本仓库。
- 再次提醒：**仅供学习交流，不得用于现实中任何非法目的。**
