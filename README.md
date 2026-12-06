# GL.iNet GL-MT5000 · ImmortalWrt 25.12 移植（照搬测试指南）

> **当前主线：`immortalwrt-25.12` / Linux 6.12.118 — 已刷机实机验证通过（2026-12-06）**
>
> 本仓库只提供**源码补丁与构建配方**。固件一律**本地编译**，不发布二进制、不使用 CI、不提供 Release 下载。
> 结论严格区分「已验证 / 仍在测试中」，未实测项不作结论，请勿用于生产环境。
>
> ⚠️ **Linux 6.18（master）阶段的内容已废弃**，全部移入 [`legacy-6.18/`](legacy-6.18/) 仅作历史存档，**请勿照搬**。
> 本项目由 WorkBuddy 通过大模型辅助测试与论证完成，作者非专业开发者。

---

## 0. 快速开始（TL;DR）

```sh
# 1) 准备 25.12 源码树（锁定基线）
git clone -b openwrt-25.12 https://github.com/immortalwrt/immortalwrt.git immortalwrt-25.12
cd immortalwrt-25.12
git checkout 7e9c221aed5a738a24d2665dc80184a84c9ec595

# 2) 应用本仓库全部补丁 + feeds + 生成 .config（一键、幂等、带自检）
git clone https://github.com/rufus159/mt5000-immortalwrt.git /tmp/mt5000-recipe
/tmp/mt5000-recipe/scripts/apply-patches.sh "$PWD"

# 3) 本地编译（约 1–4 小时，需 ~45G 磁盘）
make -j$(nproc) download
make -j$(nproc)

# 4) 产物
#    bin/targets/mediatek/filogic/immortalwrt-...-glinet_gl-mt5000-squashfs-sysupgrade.bin
```

> `apply-patches.sh` 会自动做：复制 **恰好 5 个**已验证内核补丁 → `pending-6.12/`、复制 DTS、
> 应用树补丁（设备定义/网络/升级/kconfig/去无线包）、`feeds update/install -a`、装 seed、
> `make defconfig`、以及 6 项自检。**不要手动 `cp patches/kernel/*.patch`**（详见第 4 节）。

---

## 1. 硬件与适用边界

| 项 | 值 |
|---|---|
| 设备 | GL.iNet **GL-MT5000**（Brume 3），**纯有线、无 WiFi 硬件** |
| SoC | MediaTek **MT7987A**，4×A53 / 1 GiB RAM |
| 存储 | eMMC 7.28 GiB（`mmcblk0p7` → f2fs `/overlay`，无独立数据分区） |
| 网络 | `lan1`/`lan2` = **RTL8366UB DSA** 内部 PHY（桥 `br-lan`）；`eth1` = WAN（SoC 内置 2.5G PHY）；`eth0` = DSA conduit |
| 速率 | 三个口均 2.5G |
| 目标 | `mediatek/filogic` → `glinet_gl-mt5000` |

**不要为无线立项、不要补 DTS/驱动/包**：两版 DTS 都无 `&pcie0`/WiFi 节点、
`/sys/bus/pci/devices` 空、`CONFIG_CFG80211 is not set`。官方同 SoC 的 `mt3600be` 有
`&pcie0`+`mt7990`，那是另一台有无线型号，不能套用。

**硬约束（本配方严格遵守）**：不改 LAN IP（`192.168.1.1`）/ 密码 / 首启脚本；
不加额外包/脚本/配置；包集只取官方 25.12 相对基线的差异；不引入第三方 feed。

---

## 2. 基线与环境

| 项 | 值 |
|---|---|
| 源码基线 | ImmortalWrt `openwrt-25.12` @ `7e9c221aed5a738a24d2665dc80184a84c9ec595`（2026-12-03） |
| 内核 | **6.12.118** |
| 参照机型 | GL-MT3600BE（同 MT7987A SoC，25.12 已支持）——仅作 SoC 侧参照，switch 靠本补丁 |
| 编译机 | x86_64 Linux，建议 ≥8 GiB 内存（`-j` 按内存算，每进程峰值 ~1.3G）、≥45 G 磁盘、大小写敏感文件系统 |
| 基础依赖 | `gcc g++ make git python3 flex bison libncurses-dev zlib1g-dev libssl-dev libelf-dev squashfs-tools` 等（OpenWrt 标准清单） |

### 关于网络代理
拉取源码若直连 GitHub 不通，可按需临时指定代理（**仅拉取阶段，与编译无关**）：
```sh
git -c http.proxy=http://<代理IP>:7890 clone ...
# 或 export HTTPS_PROXY=http://<代理IP>:7890
```
代理地址取决于你自己的网络环境，本配方不内置任何地址。

---

## 3. 补丁链（`patches/kernel/`，必须按序，且只有这 5 个）

复制到 `target/linux/generic/pending-6.12/`，由 `make target/linux/prepare` 应用到内核源码树。

| 顺序 | 补丁 | 作用 | 性质 |
|---|---|---|---|
| 1 | `795-10-kitsune-refactor.patch` | RTL8366UB DSA 驱动主体（17 个源文件）+ 802.1Q tagger（268 行）+ 控制帧陷阱 | 来源：PR #24237 终态 `1713e8be63` 的 6.12 回移（借 Kitsune2077 的 `patches-25.12/0001`） |
| 2 | `795-11-kitsune-refactor.patch` | `mtk_uses_dsa()` 限制 MediaTek 原生 special-tag 处理 | 同上 |
| 3 | `795-12-...debounce-phy-link-state.patch` | PHY link 状态去抖（重读 + 连续 2 周期确认） | **workaround**，具备删除条件 |
| 4 | `795-13-...unify-indirect-access-serialization.patch` | 统一 MDIO 间接访问串行化 `serial_mdio` + debugfs 观测口 | **P0 根因修复** |
| 5 | `795-14-...implement-get_stats64.patch` | `.get_stats64` 回调，按端口读硬件 MIB | **LuCI 流量统计修复** |

**关于 P0「假掉线」**：所有间接访问（OCP/MIB/table/L2/CPU）共享
`CTRL0=31 / ADDR=23 / CTRL1=21 / DATA=25`，原驱动用 4 把独立 mutex，序列可互相插入改写地址
上下文 → 坏读触发错误 carrier 翻转。官方 SDK 用单一全局 `RTKSW_API_LOCK`（545 处/27 文件）。
`795-13` 统一到一把锁对齐 SDK，实机 A/B：锁开 150s/18,328 次读坏读增量 **0**；
锁关 150s/18,878 次读增量 **7**（并抓到 `lan2 speed=-1`）。详见 [`docs/`](docs/)。

### ⚠️ 不要放进 `pending-6.12/` 的东西
- **两套草稿 `795-10`/`795-11` 原件**（早期路线 A 产物）——只保留上表 `-kitsune-refactor` 版；
- **`999-90` PPE offload 补丁**——本路线（方案 B）**跳过 PPE offload**：25.12 无
  `nf_flow_table_path.c`，且 LAN↔LAN 本就是纯 DSA 硬件直转，与 PPE 无关；
- 任何含 `rl8366ub`（漏 `t`）拼写的文件——历史上因此产生过 `implicit declaration` 编译失败。

脚本里用**显式文件名列表**而非 `*.patch` 通配，就是为了防止这些误入。

---

## 4. 树补丁与 seed（照搬最容易漏的部分）

`patches/tree/mt5000-tree-25.12.patch` 是**在干净基线 `7e9c221a` 上跑过 `git apply --check` 的标准 diff**，一处改动共 5 个文件：

| 文件 | 改动 |
|---|---|
| `target/linux/mediatek/image/filogic.mk` | 新增 `Device/glinet_gl-mt5000`（含 **`-wpad-openssl -wpad-basic -hostapd-common -wifi-scripts -ucode-mod-nl80211`** 去无线包）、factory/sysupgrade 镜像定义 |
| `.../filogic/base-files/etc/board.d/02_network` | `ucidef_set_interfaces_lan_wan "lan1 lan2" eth1` |
| `.../filogic/base-files/lib/upgrade/platform.sh` | `glinet,gl-mt5000` 加入升级/配置保留白名单 |
| `target/linux/mediatek/filogic/config-6.12` | `CONFIG_NET_DSA_REALTEK=y` / `_MDIO=y` / `_RTL8366UB=y` |
| `target/linux/generic/config-6.12` | `# CONFIG_NET_DSA_TAG_RTL8366UB_8021Q is not set`（避免非交互编译的 `(NEW)` 提问） |

`config/mt5000.seed` 关键点：
```sh
CONFIG_TARGET_mediatek_filogic_DEVICE_glinet_gl-mt5000=y
CONFIG_KERNEL_DEBUG_INFO_BTF=y
# CONFIG_KERNEL_DEBUG_INFO_REDUCED is not set   # 与 BTF 互斥，只写 BTF=y 会被 defconfig 静默丢弃
CONFIG_KERNEL_DEBUG_INFO_DWARF4=y
```

### 三个必踩的坑（脚本已处理，但请理解）
1. **必须 `feeds update -a && feeds install -a`**：25.12 源码树初始只装了 base feed，
   漏做会让 defconfig 丢掉全部 `CONFIG_PACKAGE_luci*`，在 apk 阶段致命失败：
   `unable to select packages: luci (no such package), required by default-settings`。**与驱动无关**。
2. **`git apply --check` 只验补丁格式，不验编译**：新增/修改内核补丁后必须单独跑一次
   `make target/linux/compile`，否则全量 make 会在 `target/linux` 阶段失败且静默日志看不到真因
   （需 `-j1 V=s` 抓 `error:` 行）。
3. **不要直接改 `build_dir` 里的源码**：`defconfig`/`prepare` 重跑会把它冲掉（历史上出过"假成功"编译）；
   一切改动必须固化成 `pending-6.12/` 补丁或树补丁。清 stamp 后 `make target/linux/prepare` 会重应用全部补丁。

---

## 5. 刷机后验证清单（实机跑过的项目）

刷入 sysupgrade 后（**刷机会清空 overlay，`/etc/config/system` 与 `/root/logs/` 会被重置**）：

### 5.1 固件与驱动
```sh
cat /etc/openwrt_release          # 25.12-SNAPSHOT / r0-7e9c221 / 6.12.118
grep -c rtl8366ub_sw_get_stats64 /proc/kallsyms    # 应 >=1（第四版生效）
dmesg | grep -i rtl8366ub         # lan1/lan2 Link is Up - 2.5Gbps/Full
ethtool lan1 | grep -E 'Speed|Link detected'
```
`manifest` 应约 195 行、**无线包命中 0**、luci 16 个包。

### 5.2 调试日志落盘 eMMC（重启不丢）
```sh
mkdir -p /root/logs                        # 位于 eMMC overlay，重启不丢
logread > /root/logs/system-boot-history.log   # 必须在重启 log 服务【之前】导出历史
cp /etc/config/system /root/logs/system.config.bak
uci set system.@system[0].log_file='/root/logs/system.log'
uci set system.@system[0].log_size='4096'
uci set system.@system[0].conloglevel='8'
uci set system.@system[0].klogconloglevel='8'
uci commit system && /etc/init.d/log restart
```
机制要点：`logread -f` **只 follow 启动后的新消息、不回写历史**；`validate_log_section`
**没有 `log_level` 选项**，logd 不按级别过滤，`conloglevel/klogconloglevel` 只管控制台；
内核级别 cmdline `loglevel=8` 本已全开。P0 观察所需的 `kern.info Link is Down/Up`、
`daemon.notice netifd` 是默认级别，**不需要开 debug**。
`system.log` 是追加语义、无自动轮转，长期需外部归档。路由器是 **ash，无 bash/timeout**。

### 5.3 LAN1↔LAN2 打流（需两台 2.5G 主机）
```sh
# 主机A(LAN1) 192.168.1.15:   iperf3 -s -p 5201 -D --logfile /tmp/s.log
# 主机B(LAN2):                iperf3 -c 192.168.1.15 -p 5201 -P 4 -t 20
# 反向：B 起 5202，A: iperf3 -c <B_IP> -p 5202 -P 4 -t 20
# 收尾：两端 pkill -x iperf3
```
判读口径（**DSA 硬件直转流量不进 sysfs**）：用 `ethtool -S lanX` 的
`ifInOctets`/`ifOutOctets`（正向看 `lan2 in` 与 `lan1 out`）；自 `795-14` 起
`/proc/net/dev` 与 MIB **100% 吻合**；硬件直转 CPU ~1–2%；零丢包看
`etherStatsDropEvents`/`dot1dTpPortInDiscards`/pause 帧增量 = 0。
P0 观测口 `/sys/kernel/debug/rtl8366ub/stats`：`serial_mdio=1`、**稳态下 `bad_resolved` 增量 0**。

> ⚠️ 端点网卡要对等：PCIe 直通 2.5G 网卡可达双向 2.35 Gbps；
> USB 3.0 转 2.5G 网卡 TX 单队列只有 ~0.9 Gbps，**两种数据不可互比**。

### 5.4 LuCI 流量统计（本次修复目标）
LuCI「状态-实时信息-带宽」由 `luci-bwc` 读 `/proc/net/dev`。
修复前：打流 6.17 GB 期间 `/proc/net/dev` 纹丝不动、与硬件 MIB 偏差约 5000 倍。
修复后：`/proc/net/dev` 与 `ethtool -S` 增量逐字节吻合，页面读数随流量线性上升。
`br-lan`/`pppoe-wan` 仍只统计经 CPU 的包（硬件直转不经桥），属正常。

### 5.5 真实物理插拔
拔插后日志应呈完整教科书链路：
`netifd: Network device 'lan1' link is down` → `rtl8366ub-mdio ... lan1: Link is Down`
→ `br-lan: port 1(lan1) entered disabled state`；插回 → `Link is Up - 2.5Gbps/Full`
→ `blocking` → `forwarding` → `netifd ... link is up`。

> ⚠️ **`bad_resolved` 语义澄清**：该计数器在 `795-12` 去抖逻辑里自增，含义是
> **「去抖拦下的未确认 link 状态跳变」次数**，不是「统一锁失效」。真实拔插会让它
> **+1/次状态跳变（拔 +1、插 +1 = 2），这是去抖按设计工作、不是 BUG**。
> 判断 P0 是否复发要看「**稳态下是否持续增长**」，不是看绝对值是否为 0。

---

## 6. 已验证结论（2026-12-06，第四版固件实机）

| 项目 | 结果 |
|---|---|
| 编译 | `BUILD_EXIT=0`；manifest 195 行、无线包 0、luci 16 包；System.map 含 `rtl8366ub_sw_get_stats64` |
| 双向吞吐 | **2.35 Gbps**（5.48 GB/20s，恢复 6.18 阶段基线），CPU ~2%、零丢包 |
| 流量统计 | `/proc/net/dev` 与硬件 MIB 增量 **100.00% 吻合**（旧版偏差 5000 倍） |
| P0 统一锁 | `serial_mdio=1`、稳态 `bad_resolved` 增量 0、长窗口（480s / 101min / 71.6h）0 次自发翻转 |
| 真实插拔 | phy down/up 正确上报，事件链完整；插拔后 90s 静默对照零新增事件 |
| 日志 | 调试级别落盘 eMMC `/root/logs/`，内核与 userland 标记实时写入、重启不丢 |

sysupgrade 参考校验值（第四版）：`e054d313e004f0181e1b1eb65d59b72b1af0ae24f950f961f3b334568f343fcd`
（**仅用于你自己编译后比对，本仓库不提供固件**）。

## 7. 仍在测试中（未论证，勿视为通过）

- 删除 `795-12` 去抖后需 24–72h 长窗口复核；
- carrier/speed 改读官方 SDK 的 `MAC_STATUS@0x284C` 是否更稳；
- 用户口 MTU 锁死 1500（缺 `port_change_mtu`，conduit 上限 2030，到不了 9000）；
- 更长周期（数天）稳定性、串口 UART 启动日志、initramfs/TFTP 先验后刷；
- 长期稳定后再考虑整理成 PR 提交 `immortalwrt` 上游 `openwrt-25.12` 分支。

## 8. 已知无害日志（非移植引入，无需改源码）

`legacy DT: missing interrupt-names` ×5（官方 25.12 `mt7987.dtsi`）、
GPT CRC / u-boot-env CRC（原厂分区表，只影响读 U-Boot 变量，MAC 走 factory 分区不受影响）、
deferred probe / watchdog / dependency cycle（正常）、首次启动 fstab/overlay/urandom-seed
/dropbear 抢跑 / wan6 / odhcpd（时序）、`Wireless module not found`（无硬件空转）、
`RTL8366UB DSA driver, version unknown`（6.18 原版兜底宏）。

---

## 附：目录结构

```
README.md                        本指南
config/mt5000.seed               25.12 构建配置（含 BTF 三件套）
patches/
  kernel/                       5 个已验证内核补丁（顺序应用）
  dts/mt7987a-glinet-gl-mt5000.dts
  tree/mt5000-tree-25.12.patch  设备定义/网络/升级/kconfig/去无线包（标准 git diff）
scripts/apply-patches.sh         一键应用 + feeds + defconfig + 自检
docs/                            调研与验证记录
legacy-6.18/                     ⚠️ 已废弃的 6.18 阶段内容，仅存档
```

参考来源：OpenWrt 上游 [PR #24237](https://github.com/openwrt/openwrt/pull/24237)
（GL.iNet `GLiNet-Tech`，Hongjian Zhang、Tao Luo 等）；25.12 回移补丁机制借鉴
[Kitsune2077/mt5000-immortalwrt](https://github.com/Kitsune2077/mt5000-immortalwrt)（思路致谢，
其在线编译/改 LAN IP/首启脚本的做法与本仓库约束冲突，未采用）。

许可证：GPL-2.0（见 [LICENSE](LICENSE)）
