# GL.iNet GL-MT5000 · ImmortalWrt (Linux 6.18) 移植

> **当前主线：`immortalwrt` master / Linux 6.18.60 — 基于上游 OpenWrt PR 驱动**
>
> 本仓库只提供**源码补丁与构建配方**。固件**本地编译**，不发布二进制。
> 结论严格区分「已验证 / 仍在测试中」，未实测项不作结论，请勿用于生产环境。
>
> 作者非专业开发者，本项目由大模型辅助测试与论证完成。

---

## 0. 这个仓库是什么

把 **OpenWrt 上游 PR 的 RTL8366UB 驱动**拉到 ImmortalWrt 主线，叠加本项目自研的两项实机验证修复
（P0 统一锁、流量统计），在 **Linux 6.18** 上做测试与验证。

上游 PR 尚未合并，因此本项目**借鉴而不等待**：直接取 PR 分支的驱动补丁作为 `795-10`/`795-11`，
在其上叠加自己的增量。

| 项 | 值 |
|---|---|
| 设备 | GL.iNet **GL-MT5000**（Brume 3），**纯有线、无 WiFi** |
| SoC | MediaTek **MT7987A**，4×A53 / 1 GiB RAM |
| 交换芯片 | Realtek **RTL8366UB**（内部代号 RTL8371C），DSA |
| 网络 | `lan1`/`lan2` = RTL8366UB DSA 内部 PHY；`eth1` = WAN（SoC 2.5G PHY）；`eth0` = DSA conduit |
| 目标 | `mediatek/filogic` → `glinet_gl-mt5000` |
| 内核 | **Linux 6.18**（ImmortalWrt master） |

> ⚠️ 历史分支说明：本项目此前曾在 **Linux 6.12（ImmortalWrt `openwrt-25.12`）** 上做过一版移植，
> 已完成实机验证。该路线现已**归档为历史**，主线统一到 6.18。6.12 的补丁不再维护。

---

## 1. 补丁来源（务必看清）

**5 个内核补丁，来源分两类：**

| 补丁 | 来源 | 作用 |
|---|---|---|
| `795-10-net-dsa-realtek-add-rtl8366ub.patch` | **上游 PR**（GLiNet-Tech） | RTL8366UB DSA 驱动主体（18 个源文件）+ `tag_rtl8366ub_8021q` tagger |
| `795-11-net-mediatek-use-native-dsa-special-tags.patch` | **上游 PR** | 限制 MediaTek 原生 special-tag 处理 |
| `795-12-net-dsa-rtl8366ub-debounce-phy-link-state.patch` | **本项目自研** | PHY link 状态去抖（workaround） |
| `795-13-net-dsa-rtl8366ub-unify-indirect-access-serialization.patch` | **本项目自研** | **P0 根因修复**：统一间接访问串行化 |
| `795-14-net-dsa-rtl8366ub-implement-get_stats64.patch` | **本项目自研** | **LuCI 流量统计修复** |
| `795-15-net-dsa-rtl8366ub-implement-port_max_mtu.patch` | **本项目自研** | MTU 回调（用户口可调 MTU） |

> 上游驱动补丁位于 PR `GLiNet-Tech:rtl8366ub-dsa` 分支的
> `target/linux/generic/pending-6.18/`。上游若有更新，替换 `795-10`/`795-11` 即可，
> 自研的 `795-12`~`795-15` 需按新上下文重基准（见第 5 节）。

**顺序固定 `10 → 11 → 12 → 13 → 14 → 15`**，`apply-patches.sh` 用显式清单复制，不用通配。

---

## 2. 关于 P0「假掉线」

所有间接访问（OCP / MIB / table / L2 / CPU）共享
`CTRL0=31 / ADDR=23 / CTRL1=21 / DATA=25` 这组寄存器。原驱动用 **4 把独立 mutex**
（`reg_mutex` / `phy_mutex` / `table_mutex` / `mib_mutex`），序列之间可以互相插入并改写
共享地址上下文 → 坏读触发错误的 carrier 翻转。

官方 SDK 用单一全局 `RTKSW_API_LOCK`（545 处 / 27 文件）。`795-13` 在 `serial_mdio` 开启时
把所有公开访问统一到 `phy_mutex`，对齐 SDK 的做法，并带 debugfs 观测口：

```
/sys/kernel/debug/rtl8366ub/serial_mdio   # 运行时 A/B 开关
/sys/kernel/debug/rtl8366ub/stats         # ocp_reads / overlap / bad_resolved
```

> ⚠️ **`bad_resolved` 语义**：它是 `795-12` 去抖拦下的「未确认 link 状态跳变」次数，
> **不是「统一锁失效」**。真实拔插会 +1/次（拔 +1、插 +1 = 2），这是去抖按设计工作。
> 判断 P0 是否复发看「**稳态下是否持续增长**」，不是看绝对值是否为 0。

---

## 3. 快速开始

```sh
# 1) 准备 6.18 源码树
git clone https://github.com/immortalwrt/immortalwrt.git immortalwrt
cd immortalwrt
git checkout 4765b657625ec5bbda74b44400465fe043802b30   # 已验证基线，Linux 6.18.60

# 2) 应用本仓库配方（一键、幂等、带自检）
git clone https://github.com/rufus159/mt5000-immortalwrt.git ~/mt5000-recipe
sh ~/mt5000-recipe/scripts/apply-patches.sh "$PWD"

# 3) 本地编译
make -j$(nproc) download
make -j$(nproc)

# 4) 产物
#    bin/targets/mediatek/filogic/immortalwrt-...-glinet_gl-mt5000-squashfs-sysupgrade.bin
```

`apply-patches.sh` 会自动：复制 **恰好 6 个**内核补丁 → `pending-6.18/`、复制 DTS、
应用树补丁（设备定义/网络/升级/kconfig）、`feeds update/install -a`、装 seed、
`make defconfig`、以及自检。

---

## 4. 树补丁与 seed

`patches/tree/mt5000-tree-6.18.patch` 改动 5 个文件：

| 文件 | 改动 |
|---|---|
| `target/linux/mediatek/image/filogic.mk` | 新增 `Device/glinet_gl-mt5000`（含 `-wpad-basic-mbedtls` 去无线包） |
| `.../filogic/base-files/etc/board.d/02_network` | `ucidef_set_interfaces_lan_wan "lan1 lan2" eth1` |
| `.../filogic/base-files/lib/upgrade/platform.sh` | 升级/配置保留白名单加入 `glinet,gl-mt5000` |
| `target/linux/mediatek/filogic/config-6.18` | `CONFIG_NET_DSA_REALTEK=y` 等 3 个符号 |
| `target/linux/generic/config-6.18` | RTL8366UB 的 tag 符号（避免非交互编译提问） |

### 三个必踩的坑

1. **必须 `feeds update -a && feeds install -a`**：源码树初始只装 base feed，
   漏做会让 defconfig 丢掉全部 `CONFIG_PACKAGE_luci*`，在包管理阶段致命失败。
2. **`git apply --check` 只验格式，不验编译**：改补丁后必须单独跑
   `make target/linux/compile`，否则全量 make 会在 `target/linux` 阶段静默失败。
3. **不要直接改 `build_dir` 里的源码**：`defconfig`/`prepare` 重跑会把它冲掉
   （历史上出过「假成功」编译）。一切改动必须固化成 `pending-6.18/` 补丁或树补丁。

---

## 5. 上游更新后怎么重基准自研补丁

上游 PR 若推进，`795-10` 的上下文会漂移，`795-12`~`795-15` 的 hunk 行号会失配：

```sh
cd <源码树>
sh ~/mt5000-recipe/scripts/apply-patches.sh "$PWD"
# 若失败，用 --reject 看具体冲突
git apply --reject ~/mt5000-recipe/patches/kernel/795-13-*.patch
# 检查 *.rej，手工合并后再继续
```

**最容易坏的位置**：`struct rtl8366ub_priv` 的字段布局（`795-12` 加去抖字段、
`795-13` 加 serial 字段）、`rtl8366ub_phy_read_status()` 的函数体、
`dsa_switch_ops` 的成员顺序。

---

## 6. 刷机后验证清单

```sh
# 固件与驱动
cat /etc/openwrt_release
uname -r                                              # 6.18.x
grep -c rtl8366ub_sw_get_stats64 /proc/kallsyms       # >=1（795-14 生效）
dmesg | grep -i rtl8366ub                             # lan1/lan2 Link is Up 2.5Gbps/Full
ethtool lan1 | grep -E 'Speed|Link detected'

# P0 观测口
ls /sys/kernel/debug/rtl8366ub/
cat /sys/kernel/debug/rtl8366ub/stats                 # 稳态下 bad_resolved 不增长

# 统计（795-14 生效后）
# /proc/net/dev 的 lanX 增量应与 ethtool -S lanX 的硬件 MIB 吻合
```

**判读要点**：
- DSA 硬件直转流量**不进 sysfs**，判吞吐必须用 `ethtool -S lanX` 的 `ifInOctets`/`ifOutOctets`
- `br-lan` / `pppoe-wan` 只统计经 CPU 的包，不跟打流涨，属正常口径差异
- 端点网卡要对等：PCIe 直通 2.5G 可达双向 2.35 Gbps；USB 3.0 转 2.5G（r8152）TX 单队列约 0.9 Gbps，**两者不可互比**

---

## 7. 状态

> 区分「**已在 6.18 实机验证**」（2026-11 阶段，固件 `r0+43172-4765b65762` /
> Linux **6.18.60**）与「**本仓库当前配方尚未验证**」（驱动已换代，见下）。

### ✅ 已在 6.18 实机验证（2026-11 阶段）

| 项目 | 结果 | 证据 |
|---|---|---|
| **长稳（P0 零复发）** | **71.6 h**（uptime 257,807 s / 138 次心跳）零自发 carrier 翻转；按修复前速率外推应有约 4780 次 | `守夜/72小时守夜报告` |
| **24 h 长稳** | uptime 89,123 s（≈24.8 h）、66 次心跳，四口 carrier 全程恒 1 | `守夜/24小时守夜报告` |
| **吞吐** | 路由器本机↔内网主机**单流双向 2.3–2.5 Gbps、零重传**；LAN↔LAN 硬件直通，`eth0` 计数 0、CPU 1.3% | 第四版/第六版报告 |
| **同参数吞吐（`-P 4`）** | PC WiFi → 有线 30 s：上行 853–855 Mbps、下行 1.11 Gbps（链路与历史不同，仅同批基线） | 第六版 §2.4 |
| **真实物理插拔** | lan2 断开 35.4 s、lan1 断开 14.6 s，正确上报 Down/Up 并恢复 `2500Mbps/Full`，无死锁 | `第四版-去抖/实测验证结果` §2 |
| **统计修复（`795-14`）** | `lan1`/`lan2` 每端口计数准确；`br-lan`/`pppoe-wan` 漏计是硬件直通 + PPE 卸载的正常结果 | 同上 |
| **P0 根因 A/B（`795-13`）** | 锁开 150 s / 18,328 次 OCP 读 **0 坏读**；锁关 150 s / 18,878 次 **7 次坏读** + `speed=-1` 瞬态 | 第六版 §2.3 |
| **升级路径** | `-k`（保留配置）与 `-n`（干净配置）**两条都通过**，重启约 52 s | 第六版 §2.2 |
| **VLAN/bridge** | `tag_8021q` VLAN 增删 ×3、bridge 反复摘挂 ×3，均正常、ping 0% 丢包 | 同上 §2.4 |
| **PPE 卸载** | `ppe0`/`ppe1` 存在，下行 1.1 Gbps 期间 `ppe1_bytes` 约 126 MB/s 递增 | 同上 §2.4 |

> ⚠️ 上述结论来自**旧驱动链**（`0001`–`0008`，795-10 为本地整理的 114 KB 版）。

### ✅ 本仓库当前配方**已在 6.18 实机验证**（2026-12-11 更新）

上游 PR 驱动（`795-10` 122,755 B / 4099 行）+ 本仓库自研增量的组合，已完整走通
**编译 → 刷机 → 实测** 全链路：

| 项目 | 结果 |
|---|---|
| **编译** | `BUILD_EXIT=0`，209 包，`sha256sum -c sha256sums` 全 OK |
| **六路径打流** | 全部 **2.35–2.36 Gbps** 线速（VM↔VM 硬件直转 / VM↔路由器本机双向） |
| **统一锁（795-13）** | 稳态 `bad_resolved` **持续 0**；`overlap` 每 15 s +2~4 证明锁在拦截真实竞争 |
| **serial_mdio A/B** | `1→0→1` 运行时切换复现验证，无挂死、无 dmesg 警告 |
| **MTU（795-15）** | `br-lan/lan1/lan2=1500`、`eth0=1512`、`pppoe-wan=1492`，全部自洽 |
| **debugfs** | `/sys/kernel/debug/rtl8366ub/{serial_mdio,stats}` 均可读 |
| **PPE 卸载** | 见下节 |

#### PPE 硬件卸载对照实测（决定性）

| 配置 | 四核平均 CPU | PPE BND 条目 |
|---|---|---|
| `flow_offloading_hw=1`（PPE 开启） | **1.4%** | **9 条，累计卸载 ~2.9 GB** |
| `flow_offloading_hw=0`（纯软件） | **31.5%** | 0 |

单条 PPE 条目即卸载 725,892 包 / 1,098,975,420 字节。**PPE 降低 30 个百分点，工作完美。**

#### 三种流量类型的 CPU 本质差异（避免误读）

| 流量类型 | PPE 能否卸载 | 实测四核 CPU |
|---|---|---|
| WAN↔LAN 转发（数据穿过路由器） | ✅ 能 | **1.4%** |
| LAN↔LAN 转发（交换机硬件直转） | 无需 PPE | **0.7%** |
| 路由器本机收发（iperf3 端点在路由器） | ❌ 不能（数据终点在 CPU） | 30.6% ~ 46.5% |

> ⚠️ **测 CPU 必须区分口径**：把 `iperf3` 服务端跑在路由器上时，数据是「终点」而非「过路」，
> 必须走完整本机协议栈，PPE 无法介入。这是架构决定，不是缺陷。
> 与历史记录对比时应用「转发」口径（1.4% / 0.7%，与历史 1.3% / 1.4–2.7% 吻合）。
>
> 参考：[How to Measure PPTP Throughput on OpenWrt](https://phb-crystal-ball.org/optimize-openwrt-throughput)
> 明确指出 "Keep the iperf3 server off the router itself. Otherwise the router is both
> endpoint and gateway, and you're measuring something else."

完整测试记录见 [TEST-RECORD-20261211.md](TEST-RECORD-20261211.md)。

### 仍需完成

- 24–72 h 长稳复核（`bad_resolved` 是否持续 0、carrier 是否自发翻转）
- `serial_mdio` 多轮切换压力测试（10+ 次）
- 真实网线拔插验证 carrier 上报时延
- 删除 `795-12` 去抖后的长窗口复核（根因已由 `795-13` 修复，去抖具备删除条件）
- `795-15` 已修为诚实上限 **2014**（2030 conduit − 16 tagger 开销）并补上
  `port_change_mtu`（no-op），不再是此前「声明 9000 但 `port_change_mtu` 未实现」的状态

---

## 8. 已知无害日志

`legacy DT: missing interrupt-names`（官方 dtsi 遗留）、GPT/u-boot-env CRC（原厂分区表）、
deferred probe / watchdog / dependency cycle（正常）、首次启动 fstab/overlay 时序、
`Wireless module not found`（无 WiFi 硬件的空转提示）。
**日志少是健康信号**，不要为了「日志热闹」而开 debug。

---

## 附：目录结构

```
README.md                        本指南
TEST-RECORD-20261211.md          6.18 实机测试记录汇总（含 PPE 对照实验）
config/mt5000.seed               6.18 构建配置
patches/
  kernel/                        7 个内核补丁（顺序应用：10→11→12→13→14→15 + 999-90）
  dts/mt7987a-glinet-gl-mt5000.dts
  tree/mt5000-tree-6.18.patch    设备定义/网络/升级/kconfig（5 文件合一）
scripts/apply-patches.sh         一键应用 + feeds + defconfig + 自检
```

参考来源：OpenWrt 上游 [PR #24237](https://github.com/openwrt/openwrt/pull/24237)
（GL.iNet `GLiNet-Tech`）；驱动拆分 PR [#27052](https://github.com/openwrt/openwrt/pull/27052)；
同代芯片去 SDK 化参考 [kubrickfr/openwrt-be9300](https://github.com/kubrickfr/openwrt-be9300)。

许可证：GPL-2.0（见 [LICENSE](LICENSE)）

## 固件版本状态（2026-12-12 更新）

| 版本 | SHA256(前16) | 状态 |
|---|---|---|
| v5 历史配方 | `2798AC75DD826187` | 已验证 |
| v7 debugfs+统一锁+MTU2014 | `DD5948D76EC532A0` | 已验证 |
| **v8 br-lan统计修复+默认IP8.1** | **`1FE445A547436C8E`** | ⭐ **当前刷入，全项通过** |

v8 新增：
- `999-91-luci-bwc-brlan-eth0-stats.patch`：br-lan 带宽统计改读 eth0
  （PPE 硬件卸载绕过软件桥导致 br-lan 计数接近零）
- `999-92-lan-ip-1921688.patch`：恢复出厂默认 LAN IP = 192.168.8.1

v8 实机验证：刷机（-n）→ 默认 IP 8.1 → 日志固化 → 打流 2.35 Gbps →
PPE 卸载 CPU 2.1% → bad_resolved 全程 0 → GUI br-lan 带宽显示正常。
详见 `v8固件实机验证报告-20261211.md`。

网络说明：光猫已改为路由模式，WAN 使用 DHCP（192.168.1.2），无需 PPPoE 拨号。
