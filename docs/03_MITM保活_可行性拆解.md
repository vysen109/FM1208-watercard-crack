# MITM / 预置挑战保活（绕过外部认证）——可行性拆解

> 目标：不猜密钥，让**真卡**被真读卡器的 3DES 外部认证“认证通过”后，由我方继续占用这张**已提升安全状态**的卡会话，直接发 READ/WRITE。
> 依据：FMCOS 安全状态（0–F，per DF）只在**上电**或 **SELECT DF** 时复位；EXTERNAL AUTH 成功后置为 key 记录里的 post-condition；读卡器发给卡的密文 `3DES_K(RND)` 只取决于卡发出的 RND（确定性）。
> 参考：lyc8503《逆向破解南京大学纯 CPU SAK28 FM1208 校园卡》中提出的 FM1208 MITM/保活思路。

---

## 1. 原理

一笔合法交易里，读卡器做：

```
SELECT MF → SELECT waterapp → GET CHALLENGE → EXTERNAL AUTH(3DES_K(RND))
→ SELECT 0015 → READ BINARY 9500 → READ RECORD 01 BC → SELECT waterapp(重置状态)
→ GET CHALLENGE → EXTERNAL AUTH → UPDATE RECORD 01/02
```

外部认证成功后，**卡**的安全状态寄存器被提升（不是读卡器被认证）。此后向卡发 READ/WRITE，卡只检查自己的安全状态寄存器，不检查“你是谁”。

如果能做到：
1. 让真卡先产生一个 RND 并把该 RND **交给读卡器**；
2. 读卡器照常算出 `CE = 3DES_K(RND)` 并发出来（我们拿到 CE）；
3. 把 CE 发给真卡 → 真卡验证通过、状态提升；
4. 我方继续用同一个射频场会话直接发需要权限的指令；

就能在**不知道密钥**的情况下读写这张卡。

---

## 2. 为什么要“两台设备”（角色分工）

| 角色 | 设备 | 干什么 |
|---|---|---|
| 卡侧 PM3-A | 现有 proxmark3-max（COM5） | 天线贴近真卡：选 waterapp → GET CHALLENGE 拿 RND；**保持射频场**；稍后把 CE 发给卡；成功后就地发 READ/WRITE |
| 读卡器侧 PM3-B | 新买的 PM3（刷 iceman 最新固件） | 冒充这张卡贴在刷卡机感应区：对读卡器呈现 UID/ATS，并按我方的应答表回 APDU（含把 RND 回给读卡器、把读卡器的 EXTERNAL AUTH 报文截获） |

两台设备各自与一台设备对话，**不需要实时转发**（比全透明中继简单得多）；读卡器的 CE 由 PM3-B 脚本记录后，由宿主脚本送到 PM3-A 发给真卡。

---

## 3. 关键新能力：iceman 固件原生支持 APDU 级卡模拟

RRG(iceman) proxmark3 最新 master 自带：
- Lua 脚本 `client/luascripts/hf_14a_simapdu.lua`：说明文字原文 "Simulates an ISO/IEC 14443-4 type A tag whose APDUs are answered by this script. The device forwards each I-block's APDU, the script sends the answer back… put your own logic in `answer()`."
- 固件侧 `CMD_HF_ISO14443A_SIM_APDU`（armsrc/iso14443a.c）与客户端 `SIM_APDU` 转发。

用法示例：`script run hf_14a_simapdu -t 4 -u D2AA99CF`，脚本里 `answer(apdu_hex)` 返回应答十六进制（含 SW1SW2）。

**我们只需写一个自定义 answer()：**

| 读卡器 APDU | 我方应答（来自抓包原样） |
|---|---|
| `00A40000023F00` SELECT MF | `6F15840E315041592E5359532E4444463031A5038801019000`（PSE FCI） |
| `00A40000023F01` SELECT waterapp | `6F1084087761746572617070A5049F0801029000` |
| `0084000008` GET CHALLENGE | `<预置RND:16hex>9000` |
| `0082000008<CE>` EXTERNAL AUTH | 记录/打印整条 APDU（拿到 CE）；回 `9000` |
| 其它 | `9000` |

> 注：若读卡器用按名选择（`00A40400077761746572617070`）也一并兼容。
> 预置 RND 的传递：由宿主在运行时生成带常量的 lua 副本（或给脚本加 `-r` 参数），无需改固件。
> 读卡器发来的 APDU 会由脚本 `print('>> '..apdu)` 打到 stdout，宿主抓取 `>> 0082...` 即可得到 CE。

`hf_14a_simapdu.lua` 当前不支持“应答超过读卡器帧长（chaining）”，我们的应答最长 22 字节，没问题。

---

## 4. 完整时序（预置挑战方案）

```
阶段 0  准备：卡 → PM3-A 天线；PM3-B 待命（不贴读卡器）
阶段 1  PM3-A（一个保持不退出、带 -k 的会话）：
         select waterapp → 00 84 00 00 08 → 得到 RND = R    （场保持）
阶段 2  宿主生成 lua（内含 R）并 {script run ... -u D2AA99CF} 于 PM3-B
阶段 3  把 PM3-B 贴到刷卡机感应区（或让读卡器读它）
        读卡器: SELECT MF → PM3-B 回 PSE FCI
                SELECT waterapp → PM3-B 回 waterapp FCI
                GET CHALLENGE → PM3-B 回 R+9000
                EXTERNAL AUTH(CE) → PM3-B 打印 CE、回 9000
阶段 4  宿主从 PM3-B 输出解析 CE → 发给 PM3-A 会话：
        hf 14a apdu -k -d 0082000008<CE>  → 卡回 9000（状态提升！）
阶段 5  PM3-A 同一会话继续：
        SELECT 0015 → READ BINARY 00B0950000 → READ RECORD 00B201BC00
        （测试写：UPDATE RECORD 同数据回写 / 或改记录）
```

成功标志：阶段 4 卡回 `9000`；阶段 5 读到之前 6982 拿不到的数据。

---

## 5. 预检与风险清单

| 编号 | 项目 | 状态 | 说明 / 验证方法 |
|---|---|---|---|
| R1 | PM3-A 的 `-k` 能否跨命令长时间保持场与会话 | ✅ **已实测通过** | 2026-12-21 23:5x：`-s -k` 选 waterapp → 等 4s → GET CHALLENGE 正常回 RND → 再等 6s → READ BINARY 正常回 6982（状态仍 0）；场/DF 会话未丢 |
| R2 | 新 PM3 固件是否含 `SIM_APDU` 与 `hf_14a_simapdu.lua` | ⬜ 待确认 | 到手后：`script run hf_14a_simapdu -h` 能出帮助、`hf 14a sim -h` 有相关选项；若无则用它自带的 iceman/RRG 最新固件重刷（注意选对 512K/256K 版本） |
| R3 | 读卡器是否接受 PM3 模拟卡的 UID/ATS | ⬜ 待实测 | simapdu 的 `-t 4 -u D2AA99CF`；看 PM3-B 是否收到 `SELECT`/`GET CHALLENGE`。若读卡器不认（ATS 参数不符等），再考虑用 lyc8503 的固件 patch 或手机 nfcgate |
| R4 | 从 GET CHALLENGE 到 EXTERNAL AUTH 有没有“挑战过期” | ⬜ 理论无 | 阶段 3 里读卡器发出 GET CHALLENGE 后立即自发 EXTERNAL AUTH；我们拿到 CE 后才发给真卡，时间差在秒级。只要卡把 pending RND 保留着就成立；不能拿错 CE 去试（会耗认证计数，卡1 剩 4 次） |
| R5 | 卡1 auth 状态能否做写 | ⬜ 阶段 5 实测 | 终端平时在“读前 AUTH1、写前 AUTH2”（中间重选过 DF 复位了状态）。拿到 AUTH1 的状态后先读，再试“原样回写记录”；写被拒再考虑对 AUTH2 做同样流程 |
| R6 | 读卡器反复轮询/激活模拟卡 | 低风险 | 抓包里读卡器就在不停 WUPA/激活；simapdu 脚本是循环应答的，`answer()` 对重复的 GET CHALLENGE 每次返回同一个 R 即可（CE 不变） |
| R7 | 宿主要能同时驱动两台 PM3 | ⬜ 待写 | PM3-A 用管道保持 stdin 常驻（本会话已多次用管道驱动过 pm3 客户端）；PM3-B 同样管道启动并轮询其 stdout 抓 CE；PM3-B 的 COM 口号到手后确认 |

---

## 6. 实施步骤（分阶段，每阶段有判定）

**阶段 A：验证新 PM3 的 simapdu 能力（无需读卡器、无需真卡）**
- 新 PM3 上 `script run hf_14a_simapdu -h`；成功后用现有 PM3-A 当读卡器对贴：
  PM3-A: `hf 14a apdu -s -d 00A40000023F00`、`00A40400077761746572617070`、`0084000008` 看应答是否符合预期（UID D2AA99CF）。
- 判定：能按我们的 answer() 回 FCI/RND → R2/R3 前半通过。

**阶段 B：单机模拟读卡器流程（可选，用手机 NFC 工具或 PM3-A 当读卡器）**
- 把我们改好的答案表跑通：SELECT MF→FCI、SELECT 3F01→FCI、GET CHALLENGE→R、EXTERNAL AUTH→记 CE。
- 判定：CE 能被稳定抓到。

**阶段 C：全流程（需读卡器在场）**
1. 卡1（D2AA99CF）贴 PM3-A 天线；跑宿主脚本 stage1：select waterapp → GET CHALLENGE → RND 写文件；PM3-A 会话保持不退出；
2. 启动 PM3-B simapdu（带 RND）；
3. 把 PM3-B 贴刷卡机感应区；宿主轮询 PM3-B 输出里的 `>> 0082` 拿到 CE（最长等 ~60s）；
4. 宿主给 PM3-A 发 `0082000008<CE>` → 看到 `9000`；
5. 立即发 `SELECT 0015` → `READ BINARY 00B0950000` → `READ RECORD 00B201BC00`，保存输出；
6. （可选）试 `UPDATE RECORD` 原样回写记录1（不改数据）验证写权限；
7. 成功后：这组结果即为**免密钥读取卡内数据**；后续可扩展为改记录（改前先备份原值）。

**失败回退**：
- 若 R3 失败（读卡器不认模拟卡）：换用 lyc8503 的 `proxmark3_emulate.patch` 固件路线（需要编译固件），或手机 nfcgate（HCE 模拟 + 静态应答补丁）；
- 若读卡器在 INTERNAL AUTH 之类的地方额外校验（我们卡没有内部认证密钥，按理不会）：再分析；
- 卡1 若某步把 auth 计数耗掉（我们不主动发错误 CE，仅当 CE 不匹配才会 63Cx）——先观察 `<<<` 状态字再决定。

---

## 7. 工作量与成功率粗估

| 项 | 估计 |
|---|---|
| 新 PM3 到位 + 确认 simapdu（必要时刷官方 iceman 固件） | 0.5–1 小时（刷机成功是前提） |
| 写自定义 lua answer + 宿主编排脚本（PowerShell，管道驱动两台 pm3 客户端） | 1–2 小时 |
| 阶段 C 实机联调（读卡器兼容性、时序重试） | 0.5–1 小时，可能反复 |
| 成功概率 | 中上：协议基础（状态保持、CE 确定性）都成立，关键未知只有“读卡器是否接受模拟卡”和“新设备能否跑 simapdu”。估算 55–75% |
| 风险 | 不烧卡、不耗 key 计数（不发送错误 CE）；最坏是新 PM3 刷机麻烦或读卡器不认模拟卡 |

---

## 8. 备选（若 MITM 走不通）

1. **手机 nfcgate HCE + 静态应答**：lyc8503 已把“手机模拟 FM1208 给读卡器”跑通（patch 版 nfcgate）；把 GET CHALLENGE 的应答改成预置 RND 即可复制上述流程。缺点：HCE 的 UID 与真卡不同（该文说部分读卡器不认）。
2. **TID 魔法 CPU 卡克隆**（hf fmcos tid*，authexternal 任意 key 回 9000）。
3. **密钥情报**：水控机型号/发卡软件/同批卡。
