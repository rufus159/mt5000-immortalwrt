# ⚠️ 已废弃：Linux 6.18（ImmortalWrt master）阶段存档

**本目录内容已废弃，请勿照搬。**

- 当前主线是 **ImmortalWrt `openwrt-25.12` / Linux 6.12.118**，见仓库根目录
  [`README.md`](../README.md)。
- 本目录仅为历史存档，记录早期在 ImmortalWrt `master` @ `4765b65762`
  （Linux **6.18.60**）上做的移植工作，保留以便追溯 P0 根因论证过程与测试思路。
- 这些补丁（`0001`–`0008`）、`build-local-6.18.sh`、seed 与文档
  **不适用于 25.12**，直接套用会因内核跨 6 个小版本（DSA/MediaTek/PPE API 差异）而失败。

## 目录内容

| 路径 | 说明 |
|---|---|
| `README-6.18.md` | 当时的 README（进展、根因论证、硬件实测） |
| `patches/0001..0008` | 8 个 `format-patch` 提交：0001–0004 来自 OpenWrt PR #24237，0005 `get_stats64`、0006 `port_max_mtu`、0007 PHY 去抖、0008 统一 MDIO 串行锁 |
| `config/mt5000-6.18.seed` | 6.18 阶段构建 seed |
| `scripts/build-local-6.18.sh` | 6.18 阶段本地编译脚本（基线 master `4765b65762`） |
| `docs/` | P0 根因定位报告、官方 SDK 源码分析、主线路线评估 |

## 与 25.12 主线的关系

25.12 移植**复用了** 6.18 阶段的三项自研增量思路，但全部重新基准化：

| 6.18 | 25.12 对应 | 变化 |
|---|---|---|
| `0005` get_stats64 | `795-14` | 按 25.12 重构版驱动的 MIB 枚举重写 |
| `0007` PHY 去抖 | `795-12` | 保留，仍属 workaround |
| `0008` 统一锁 | `795-13` | 保留，重基准化到 6.12 |

驱动主体改借 Kitsune2077 的 PR #24237 终态 6.12 回移（`795-10`/`795-11`），
并**跳过 PPE offload**（25.12 无 `nf_flow_table_path.c`）。
`0006`（`port_max_mtu`）因缺 `port_change_mtu` 且 conduit 上限 2030，
**未移植**，属 25.12 主线的「仍在测试中」项。

## 仍具参考价值的部分

- P0 假掉线根因论证（官方 SDK 单一全局 `RTKSW_API_LOCK` vs 4 把独立 mutex）；
- 实机 A/B 验证方法（debugfs 运行时开关 + 坏读计数）；
- 长窗口守夜与判读 `Link is Down` 的口径（区分人为 ifdown/ifup 与 P0 复发）。

这些结论在 25.12 主线继续成立，已整理进根目录 README 与 `docs/`。
