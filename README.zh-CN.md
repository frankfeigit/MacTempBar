# MacTempBar

一个很小的 macOS 菜单栏工具，只显示 **CPU 温度、GPU 温度、整机功耗和风扇转速**，没有别的。不需要 `sudo`，不装辅助程序，也不装内核扩展。同一个 App 同时支持 Intel 和 Apple Silicon 的 Mac。

[English](README.md)

![MacTempBar 截图](docs/screenshot.png)

```
CPU 52° GPU 48° 11W FAN 0
```

## 功能

- **菜单栏显示四个数值**：CPU 温度、GPU 温度、整机功耗（W）、风扇转速（RPM），每一项都可以单独隐藏。
- **点开弹窗看详情**：每一项都显示当前数值、数据来自哪个传感器，以及最近 10 分钟的曲线（每个风扇单独一条）。
- **全部传感器**：Apple Silicon 上可以看到 CPU、GPU、ANE 各自的功耗；Intel 上可以看到每个核心的温度；还有 SoC 芯片温度。
- **不需要管理员权限**：所有数据都以普通用户权限读取。App 不会向 SMC 写入任何东西，也不能改变风扇转速。
- **占用资源很少**：弹窗关闭时 CPU 占用约 0.3–0.7%，内存约 60 MB。
- **能识别睡眠**：Mac 睡眠或锁屏时暂停采样，曲线在这段时间断开，不会画出一条假的连线。
- **中文 / English 界面**，°C / °F，刷新间隔 1/2/5 秒，可以设置开机启动。
- **诊断导出**：点一下就能把所有传感器的数据保存成 JSON 文件，方便为新机型添加支持。

## 系统要求

- macOS 13 Ventura 或更高版本
- Intel 或 Apple Silicon 的 Mac

## 安装

1. 从 [Releases](../../releases) 下载 `MacTempBar-x.y.z.zip`。
2. 解压，把 **MacTempBar.app** 拖进“应用程序”文件夹。
3. 打开它。App 用 Developer ID 签过名，并且通过了 Apple 公证，可以正常打开。
4. 可选：在弹窗里点 **设置…**，打开 **开机启动**。

## 已测试的机型

| 机型 | 型号标识 | 状态 |
|---|---|---|
| MacBook Pro 13 英寸 2020（Intel Core i5，两个雷雳 3 接口） | `MacBookPro16,3` | 已专门调校 |
| MacBook Pro 14 英寸 M4 Pro | `Mac16,8` | 已专门调校 |
| Mac mini M4 | `Mac16,10` | 已专门调校 |
| 其他 Intel / Apple Silicon Mac | — | 使用通用规则（一般能用，精度可能差一些） |

Mac 的传感器名称没有公开文档，不同机型各不相同，即使芯片一样也可能不同。没有专门调校过的机型会按通用规则读取。如果你的 Mac 上读数不对，请看下面的“帮忙支持你的 Mac”。

## 数据来源

| 指标 | 来源 |
|---|---|
| CPU / GPU 温度 | 按机型挑选的 SMC 温度传感器；Apple Silicon 在读不到时改用 IOHID 的芯片温度 |
| 整机功耗 | SMC `PSTR`（整机功耗）。读不到时依次改用电池遥测数据、Apple Silicon 的 SoC 能耗计数器（会标注为 “SoC”） |
| 风扇转速 | SMC `F{n}Ac`。显示“停转”表示风扇确实停着，这在 Apple Silicon 笔记本上很常见 |

弹窗里会一直显示每一项数值用的是哪个来源。

## 帮忙支持你的 Mac

1. 打开弹窗 → **导出诊断信息…**，保存文件。
2. 到 [Issues](../../issues) 新建一个问题，写上你的 Mac 型号，并附上这个 JSON 文件。

这个文件里只有硬件信息（型号标识、CPU 名称、macOS 版本）和传感器的原始读数，没有任何个人信息。App 也不会通过网络发送任何东西，文件一直留在你的电脑上，直到你自己决定分享它。

## 隐私

MacTempBar 不会进行任何网络连接，也不收集任何数据。

## 为什么不上 Mac App Store？

App Store 的应用必须运行在沙盒里，并且只能使用公开 API。可是在沙盒里读不了 SMC，也用不了 IOReport 和 IOHID 这些接口，其中一部分还是私有 API。所以 MacTempBar 在这里发布，并且经过签名和公证。

## 从源码编译

需要 Xcode（Swift 5.9 或更高版本），没有任何第三方依赖。

```bash
git clone https://github.com/frankfeigit/MacTempBar.git
cd MacTempBar
swift build            # 调试版编译
swift test             # 运行单元测试
./scripts/build_app.sh # 生成 Universal 版 build/MacTempBar.app（临时签名）
open build/MacTempBar.app
```

项目里附带一个命令行探测工具，排查问题时可以用：

```bash
swift run sensorprobe live 30          # 每 2 秒打印一次读数
swift run sensorprobe live 30 --debug  # 同时打印聚合计算的细节
swift run sensorprobe dump --out d.json
swift run sensorprobe smc | grep '^T'  # 列出 SMC 的原始温度 key
```

维护者：`scripts/release.sh` 会编译、用 Developer ID 签名、提交公证并附加公证票据。运行前需要设置 `SIGN_IDENTITY`，并在钥匙串里保存 `notarytool` 的凭据，具体见脚本开头的说明。

## 免责声明

MacTempBar 用到了 macOS 没有公开文档的接口，以后的 macOS 更新可能会改动或删除它们。读数仅供参考，不提供任何担保。

## 致谢

开发过程中参考了这些项目和文档：[Stats](https://github.com/exelban/stats)、[macmon](https://github.com/vladkens/macmon)、[iSMC](https://github.com/dkorunic/iSMC)，以及 [Asahi Linux 的 SMC 文档](https://asahilinux.org/docs/hw/soc/smc/)。

## 许可证

[MIT](LICENSE) © 2026 frankfeigit
