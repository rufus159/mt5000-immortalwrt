# GL-MT5000 测试记录汇总（2026-12-11）

> 汇总本会话全部已验证测试结果
> 固件：`mt5000-final` / SHA256 `dd5948d76ec532a0f1989d377e08831e7bd1a8f68543d124420d45c8c1a7d468`
> 基线：ImmortalWrt master `4765b65762` / Linux 6.18.60 / target `mediatek/filogic`

---

## 一、固件内容与基础验证

| 项 | 结果 |
|---|---|
| 版本 | `r0+43172-4765b657625`，内核 6.18.60 |
| 包数 | 209（172 基础 + 37 测试包依赖） |
| 测试包 | iperf3 / ethtool / python3 / htop / tcpdump 全部内置 |
| LAN IP | 192.168.1.1（官方默认，未改） |
| WAN | PPPoE 自动拨号成功 |
| 外网 | ICMP 0% 丢包 |
| 硬件卸载 | `flow_offloading=1`、`flow_offloading_hw=1` |

### MTU（795-10 修复后）

| 接口 | MTU | 判定 |
|---|---|---|
| br-lan / lan1 / lan2 | 1500 | ✅ |
| eth0 (conduit) | 1512 | ✅ 1500 + 12 字节 DSA tag 开销 |
| pppoe-wan | 1492 | ✅ |

修复内容：`port_max_mtu` 从虚假的 9000 改为 `RTL8366UB_USER_MAX_MTU (2030-16=2014)`，
并补上 `port_change_mtu`（no-op）。当前实际 MTU 不受影响，仅消除隐患。

---

## 二、六路径打流（iperf3 -P 4）

| 测试 | 路径 | 吞吐 | bad_resolved 增量 |
|---|---|---|---|
| T1 | alpine(.16) → 编译VM(.15)　LAN2→LAN1 硬件直转 | **2.36 Gbps** | +0 |
| T2 | 编译VM(.15) → alpine(.16)　LAN1→LAN2 硬件直转 | **2.36 Gbps** | +0 |
| T3 | alpine(.16) → 路由器(.1)　LAN→本机收 | **2.35 Gbps** | +0 |
| T4 | 编译VM(.15) → 路由器(.1)　LAN→本机收 | **2.35 Gbps** | +0 |
| T5 | 路由器(.1) → alpine(.16)　本机发→LAN | **2.35 Gbps** | +0 |
| T6 | 路由器(.1) → 编译VM(.15)　本机发→LAN | **2.35 Gbps** | +0 |

全部达到 2.35–2.36 Gbps 线速，`bad_resolved` 全程零增长。

---

## 三、⭐ PPE 硬件卸载验证（决定性实验）

> 用户质疑："MT7987A 本身支持硬件卸载，CPU 不该这么高"
> 实测证明：**PPE 工作完美，CPU 高只出现在"路由器本机收发"场景**

### 3.1 PPE 开/关对照（WAN↔LAN 真实下载，4 并发）

| 配置 | 四核平均 CPU | PPE BND 条目 |
|---|---|---|
| **hw=1（PPE 开启）** | **1.4%** | **9 条，累计卸载 ~2.9 GB** |
| hw=0（PPE 关闭） | **31.5%** | 0 |

**PPE 卸载降低 30 个百分点，效果极其显著。**
单条 PPE 条目即卸载 725,892 包 / 1,098,975,420 字节（约 1.1 GB）。

### 3.2 三种流量类型的 CPU 本质差异

| 流量类型 | PPE 能否卸载 | 实测四核 CPU |
|---|---|---|
| **WAN↔LAN 转发**（数据穿过路由器） | ✅ 能 | **1.4%** |
| **LAN↔LAN 转发**（交换机硬件直转） | 无需 PPE，交换机直转 | **0.7%** |
| **路由器本机收发**（iperf3 端点在路由器） | ❌ **不能**（数据终点在 CPU） | 30.6% ~ 46.5% |

**结论**：PPE 是转发加速器，只卸载"过路"流量。
iperf3 跑在路由器上时数据是"终点"而非"过路"，必须走完整本机协议栈
（socket 缓冲 → TCP 分段 → 用户态拷贝），PPE 无法介入——这是架构决定，不是缺陷。

### 3.3 与历史记录的一致性

| 历史记录（README） | 本次实测 | 判定 |
|---|---|---|
| LAN↔LAN 硬件直通 1.66 Gbps 时四核 1.3% | **0.7%** | ✅ 吻合 |
| WAN↔LAN PPE 卸载 1.1 Gbps 时四核 1.4–2.7% | **1.4%** | ✅ 吻合 |

**固件转发性能无退化。**

### 3.4 公开资料印证

- [How to Measure PPTP Throughput on OpenWrt](https://phb-crystal-ball.org/optimize-openwrt-throughput)：
  "Keep the iperf3 server off the router itself. Otherwise the router is both endpoint
  and gateway, and you're measuring something else."
- [Optimising CPU usage on OpenWrt router](https://dariusz.wieckiewicz.org/en/optimising-cpu-usage-on-openwrt-router/)：
  OpenWrt 普遍存在 "first core was working overtime while the other three were slacking off"
  （单核过载），irqbalance 仅能带来 "slight improvement"

> ⚠️ 未找到 MT7987A 在"本机收发"场景下的 40% 公开实测先例。
> 同 SoC 产品（GL-MT3600BE）的公开数据只记吞吐（2.35 Gbps，与我们一致），未记 CPU。

---

## 四、统一锁（795-13）效果验证

### 4.1 bad_resolved 稳态

| 时间 | ocp_reads | overlap | bad_resolved |
|---|---|---|---|
| 0s | 2351 | 35 | **0** |
| 15s | 2441 | 37 | **0** |
| 30s | 2525 | 40 | **0** |
| 45s | 2615 | 44 | **0** |

**统一锁默认开启下，坏读持续为 0**，直接验证 P0 根因修复有效
（历史记载锁关时有 7 次坏读）。

### 4.2 overlap 计数

每 15 秒增长 +2~4，证明**确实存在并发访问**，被 `phy_mutex` 正确串行化。

### 4.3 serial_mdio 运行时 A/B

完整复现 `1 → 0 → 1`：

| 步骤 | 结果 |
|---|---|
| 切到 0 | dmesg 正常 `serial_mdio switched to 0` |
| 关锁 15s | 连续 5 次读 stats 全部 rc=0，ocp_reads 857→923 |
| 切回 1 | dmesg 正常，5 次读 stats 全部 rc=0 |
| 全程 | 无挂死、无 dmesg 警告、bad_resolved 始终 0 |

### 4.4 debugfs 节点

```
/sys/kernel/debug/rtl8366ub/serial_mdio   (0644, 运行时 A/B 开关)
/sys/kernel/debug/rtl8366ub/stats         (0444)
```
stats 格式：`serial_mdio=1 / ocp_reads= / overlap= / bad_resolved= / ocp_active=`

---

## 五、CPU 单核分布（本机收发场景，供参考）

路由器→alpine 2.35 Gbps 时：

| 核心 | busy 平均 | softirq 峰值 |
|---|---|---|
| cpu0 | 45.2% | 27.0% |
| cpu1 | 14.1% | 0.9% |
| cpu2 | 38.0% | **46.0%** |
| cpu3 | 16.3% | 1.0% |

softirq 集中在 cpu0/cpu2（`rps_cpus=4` 原厂配置导向 cpu2），cpu1/cpu3 基本空闲。

### RPS 调优实验结果：无效，已恢复原厂

| 配置 | 单向汇总 | 双向吞吐 |
|---|---|---|
| 原厂 rps=4 | 27~31% | 2.26 Gbps |
| rps=f（全核） | 22.9~26% | **2.23 Gbps（-1.3%）** |
| rps=c | 32.4% | 2.31 Gbps |

`rps=f` 虽降汇总 CPU，但 **cpu0 始终 46–52% 降不下来**（该路径不受 RPS 控制），
且双向吞吐下降。**已恢复原厂**：`rps_cpus=4`、`irq 0-3`、`netdev_max_backlog=1000`。

---

## 六、长期跟踪部署

路由器 `/root/tracker.sh` 后台运行，每 60 秒采集到 `/root/track/track.csv`：

```
ts, carrier1, carrier2, serial_mdio, ocp_reads, overlap, bad_resolved,
ocp_active, bnd, cpu_idle, mem_free, temp
```

---

## 七、调查过程中的重要教训

### 7.1 一次服务挂死事件的正确归因

刷机后 2 分钟即做切换测试 → SSH/HTTP 挂死（ping 正常）→ 需物理重启。

**初判归因 serial_mdio 切换，已用实验推翻**（恢复后完整复现切换全程正常）。
真实原因更可能：刷机后初始化未完成 + 测试脚本每次新建 SSH 连接未 close 耗尽 dropbear
（佐证：restart 后出现双 dropbear 实例 PID 2819+4181）。

**教训**：
1. 刷机后等系统稳定 ≥5 分钟再测试
2. 测试脚本必须复用 SSH 连接
3. **归因必须实验验证，不能凭时间相关性下结论**
4. **比较性能数据前必须确认测试口径一致**（CPU 44% 误判的根源）

### 7.2 795-13 补丁的 6 个缺陷（本会话全部修复）

| # | 缺陷 | 修复 |
|---|---|---|
| 1 | `__rtl8366ub_reg_read/write` 定义 static 却跨文件调用 | 去 static + 头文件声明 |
| 2 | `DEFINE_SHOW_ATTRIBUTE` 参数名错误 | 改为基础名 |
| 3 | 插入声明未更新 hunk 计数 | `+112,7` → `+112,9` |
| 4 | Python 整文件读写截断源码末尾 | 补 `}`/`module_exit` |
| 5 | lock/unlock 各判断一次 `serial_mdio`（竞态） | `bool locked` 局部快照 |
| 6 | 后台等待脚本用不存在的 `python` 命令 | 改 `py` |

**这解释了 0008 当年为何「未进正式配方」——不只是路径问题，它根本编不过。**

---

## 八、⭐ PC/手机上网确认（此前悬置问题闭环）

**2026-12-11 00:22 用户确认：PC 和手机实际网页访问已正常。**

这个从项目早期就悬置的"能 ping 通但网页打不开"问题，至此闭环。

### 8.1 确认时的系统状态快照

| 项目 | 状态 |
|---|---|
| 固件 | `r0+43172-4765b657625` / 6.18.60 |
| 运行时长 | 1 小时 6 分 |
| **MTU** | br-lan/lan1/lan2 **1500**、eth0 **1512**、pppoe-wan **1492** |
| 硬件卸载 | `flow_offloading=1`、`flow_offloading_hw=1`、`fullcone=1` |
| PPE 条目 | ppe0 BND=1、ppe1 BND=1（正常工作） |
| 统一锁 | `serial_mdio=1`、`bad_resolved=6`（拔插测试累计，稳态不增长） |
| WAN | PPPoE up，`172.17.22.195` |
| DHCP 租约 | 6 个 |
| ARP 活跃设备 | 10 台（含 PC `192.168.1.217`） |
| 外网 | ICMP 3/3 收到，0% 丢包 |
| DNS | `www.baidu.com` → `183.240.99.224` 解析正常 |

### 8.2 与 v2/v3 时代故障的对比

| 版本 | MTU 相关配置 | PPE | 上网状态 |
|---|---|---|---|
| v2（P1 + 修正 795-15） | `port_max_mtu` 声明 **9000**（虚假） | 无 999-90 | ❌ PC/手机无法上网 |
| v3（P1 + 999-90） | 同上，9000 | 有 | ⚠️ 未完全解决 |
| **v7（当前）** | `port_max_mtu` = **2014**（诚实）+ `port_change_mtu` | 有 | ✅ **正常** |

### 8.3 归因分析（谨慎结论）

v2/v3 时代"能 ping 通、DNS 正常，但网页打不开"的典型特征是大包失败，
而 v7 相对 v2/v3 的两个关键差异是：

1. **MTU 声明从虚假 9000 改为诚实的 2014**，并补上 `port_change_mtu`
2. 底层驱动换为历史配方（0001~0007 = 上游 PR 原件）

> ⚠️ **不能仅凭此断定 MTU 是唯一原因**。本次是"多变量同时变化"
> （驱动换代 + MTU 修复 + 795-13 统一锁 + 999-90），未做单变量对照。
> 若要严谨归因，需设计 A/B：在 v7 基础上单独回退 MTU 补丁再测。
> 但用户已确认可用，且无立即复现需求，此项**记录为"未严格归因、但已解决"**。

---

## 九、待办

1. 长稳观察 24h：bad_resolved 是否持续 0、carrier 是否自发翻转
2. ~~serial_mdio 多轮切换压力测试~~ ✅ 已完成（12 轮全通过）
3. ~~真实网线拔插验证 carrier 上报时延~~ ✅ 已完成（见 PLUG-TEST）
4. ~~PC/手机实际上网验证~~ ✅ **已确认正常（2026-12-11 00:22）**
5. 评估是否需要 `bridger`（原项目曾有意禁用，因其拉 eBPF 链条）
6. （可选）若要严谨锁定上网故障根因，做 MTU 单变量 A/B 回退测试
