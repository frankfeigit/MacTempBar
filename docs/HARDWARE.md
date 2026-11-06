# HARDWARE.md — 硬件数据规则与实测记录

> 不要整份读取。任务里写了“参考 §N”，就只读那一节（例如 `sed -n '/^## §1/,/^## §2/p' docs/HARDWARE.md`）。

## §1 读数规则（Aggregator / Sampler 用）

- **合理范围**：温度 5–125 °C；功耗 0–300 W；风扇 0–10000 RPM。超出范围的读数丢弃。
- **无效值（Apple Silicon 实测）**：`flt` 温度 key 会间歇返回 **40.0、-4.0、0.0、2.2**。-4.0、0.0、2.2 会被范围过滤掉；40.0 要单独过滤：原始字节恰好是 `00 00 20 42` 时丢弃这一次读数。
- **按单次读数过滤，不按 key 永久排除**。所有 key 都只是间歇有效，不同 key 的有效时段互相错开；负载越高，有效比例越高。
- 每次采样都要重新挑出当时有效的读数再聚合（avg 或 max，由 profile 指定）。
- **温度必须做 EMA 平滑**（alpha 默认 0.3）。因为每次参与聚合的 key 子集不同，原始平均值会跳动几度。风扇和功耗不做平滑。
- **来源切换和沿用规则（2026-11-05 修订）**：每个温度指标有一个按顺序排列的 source 列表。
  1. 当前 source 本次有有效读数，就用它。
  2. 当前 source 本次没有有效读数，但距离它上一次有效读数不超过 `holdSeconds`（profile 里按指标配置，默认 10 秒），就**继续沿用它上一次的值，不切换到下一个 source**。原因：不同 source 之间有几度的固定偏差，来回切换会让数值跳动。
  3. 超过 `holdSeconds` 仍无效，再切换到列表里的下一个 source；当前 source 一旦重新有效，就立刻切回去。
  4. 所有 source 都无效且都超过沿用时间，才显示 `--`。
- **M4 Pro 实测（GPU 完全空闲）**：所有 `Tg` key 会一起返回 -4.0，并且连续无效最长约 9 秒，之后又恢复有效。所以 GPU 的 `holdSeconds` 设为 30。`TVMR`（M4 Pro）和 `TVV0`（M4 mini）一直有效，GPU 满载时会跟着升温，数值比 Tg 高约 2°C，作为 GPU 的第二个 source，标签为 "GPU (nearby sensor)"。
- **风扇停转**：`F{n}Ac = 0` 是正常的停转状态，不是读取失败，UI 显示 "0 rpm"。
- 卡死检测：某个 key 连续 60 次数值完全相同，而同期同类的其他 key 有变化，就标记为 stale 并排除。

## §2 Profile 与启发式分类

- **`Resources/profiles/*.json` 是权威数据**，由人工根据 H1 数据编写。代理不得修改其中的 key。
- 匹配逻辑：先按 `match.arch` 和 `match.hwModel` 匹配；匹配不上时用下面的启发式规则。
- Schema 要点：每个 source 有 `kind`（smc / hid / ioreport / battery）、`aggregate`（avg / max）和 `label`。hid source 用 `namePattern` 匹配传感器名。可选的 `details` 数组是弹窗里额外显示的项目。`gpuTemp.fallbackToCpu` 为 true 时，GPU 没有数据就显示 CPU 温度并标注 "≈CPU"。
- **启发式规则（只用于没有 profile 的机器）**：
  - Apple Silicon：`flt` 类型中，前缀 `Tp`、`Te` 归 CPU，`Tg` 归 GPU。
  - Intel：CPU 用 `TCXC`，读不到再用 `TC0P`/`TC0D`/`TC0E`/`TC0F`；GPU 用 `TCGC`，读不到再用 `TG0D`/`TG0P`。
  - 风扇：`FNum` 加上 `F{n}Ac`/`F{n}Mn`/`F{n}Mx`。
- **HID 归类**：名字含 `tdie` → CPU 备用来源。
  - **排除名单**（不管数值是否在范围内）：`tcal`、`tdev`、`battery`、`gas gauge`、`NAND`。
  - 同名传感器会出现多条：按名字分组，取组内最大值。
  - M4 的 HID 里没有 GPU 传感器。

## §3 整机功耗降级链与电池

- Apple Silicon：`SMC PSTR` → `Battery SystemLoad` → `IOReport CPU+GPU+ANE`（标注 "SoC"）
- Intel：`SMC PSTR` → `SMC PDTR` → `Battery V×I` → `SMC PCPT`（标注 "CPU only"）。**Intel 不使用 `SystemLoad`。**
- 所有机器都以 `PSTR` 为首选，它是实时值。
- `SystemLoad` 刷新慢（Intel 上 10 秒内一直不变，M4 上几秒更新一次），只作备用。连续 5 次采样数值完全相同、而同期 `PSTR` 或 IOReport 有变化时，判定为低刷新率，不再选用。
- **电池状态**：电流 > 0.05 A 为 charging，< -0.05 A 为 discharging，其余为 idle。
- **"V×I" 来源只在 discharging 且 `ExternalConnected == false` 时可用**。插着电源时电流也可能是 -0.11 A。
- **有没有物理电池**：看 `BatteryInstalled`，读不到时用 `Voltage > 0` 判断。Mac mini 有 AppleSmartBattery 服务和 SystemLoad，但没有物理电池（Voltage = 0）。没有物理电池时，不显示电池 UI，V×I 来源不可用。
- UI 必须显示当前功耗数据来自哪个来源。

## §4 IOReport 通道规则

- 只用名字**精确以 `CPU Energy` 结尾**的通道算 CPU 功耗，只用 `GPU Energy` 算 GPU 功耗，名字以 `ANE` 开头的通道算 ANE 功耗。
- **不要**再把 `PACC*_CPU`、`EACC_CPU`、各个核心的通道、`PCPUDTL*`、`ECPUDTL*`，或名为 `GPU` 的那个通道加进去，否则会重复计算。
- 单位要按每个通道自己的单位换算：mJ /1e3、uJ /1e6、nJ /1e9。GPU 的单位是 nJ，其他大多是 mJ。
- 这是 SoC 功耗，不是整机功耗。Intel 上读不到 IOReport，属于正常情况。

## §5 三台机器实测摘要

| | intel-mbp13 | m4pro-mbp | m4-mini |
|---|---|---|---|
| hw.model | MacBookPro16,3 | Mac16,8 | Mac16,10 |
| CPU 温度 | `TCXC`：52 → 90°C | Tp/Te 基准 key：49 → 58°C（GPU 满载时 66°C） | Tp/Te 基准 key：31 → 36°C（GPU 满载时 45°C） |
| GPU 温度 | `TCGC`：51 → 71°C | Tg 基准 key：45 → 70°C | Tg 基准 key：31 → 52°C |
| 整机功耗 | `PSTR`：12 → 42 W | `PSTR`：12 → 50 W | `PSTR`：4 → 18 W（GPU 满载） |
| 风扇 | 1 个，1200–7200 | 2 个，最低约 2300，低温时会停转 | 1 个，空闲约 1000 |
| 电池 | 有 | 有 | 无物理电池 |

- M4 和 M4 Pro 的 `Tp` key 都是三个一组：基准值、基准值加固定偏移（派生值，M4 Pro 偏移 +5.5/+6.2/+9.2，M4 偏移 +8.8/+11.8）、窗口聚合值。profile 里只用基准值。
- M4 mini 的 GPU key 偶尔会出现一次采样全部无效的情况，靠“沿用上一次有效值”规则补上。
- Intel 的风扇转速是 `flt` 类型；拆分功耗看 `PCPT`（CPU 封装）、`PCPC`（核心）、`PCPG`（核显），三者都是 `sp87` 类型。

## §6 C 层参考（只在修改 CSensors 时读）

### SMC
- 结构体 `SMCParam` 必须是 80 字节（smc.c 里有 `_Static_assert`）。
- 连接时优先使用 `AppleSMCKeysEndpoint`，否则用第一个 `AppleSMC` 服务。selector 用 2；`data8` 的值：9 读 key 信息，5 读值，8 按索引取 key 名。
- 解码：`spXY` 为大端 Int16 / 2^Y；`fpXY` 为大端 UInt16 / 2^Y；`flt ` 为**小端** Float32；`ui*`/`si*` 为大端。类型字符串是 4 个字符，可能带尾随空格。

### HID
- 匹配条件 `PrimaryUsagePage = 0xff00`、`PrimaryUsage = 5`；事件类型 15，取值 field 为 `15 << 16`；传感器名取属性 `"Product"`。私有函数只在 hid.c 里声明。

### IOReport
- 用 `dlopen("/usr/lib/libIOReport.dylib")` 加载；组名 `"Energy Model"`；订阅前先 `CFDictionaryCreateMutableCopy`；差值字典的 key 是 `"IOReportChannels"`。

### 电池
- `AppleSmartBattery`：`PowerTelemetryData` 里的 `SystemLoad`/`SystemPowerIn` 单位是 mW；`Voltage` 单位 mV；`InstantAmperage` 单位 mA，按 Int64 补码读取；`ExternalConnected` 和 `BatteryInstalled` 是 bool。
