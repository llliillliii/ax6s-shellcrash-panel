# MiWiFi 开发版 1.2.7（RB03）优化建议

以下结论基于 **1.2.7 官方固件解包 rootfs**（`miwifi_rb03_firmware_stable_1.2.7.bin`，MD5 `5eedf1632ac97bb5a6bb072c08603ed7`）与 ShellCrash 官方 `mi_snapshot` 适配逻辑核对得出。

> 本节只提供**只读诊断与建议**。执行 `sh panel/check.sh` 可查看当前设备命中的项目；任何系统级改动都需要你确认后再手动执行。

## 1. 建议关闭自动 OTA 检查（优先级高）

1.2.7 `/etc/crontabs/root` 默认包含：

```cron
48 3,4,5 * * * /usr/sbin/otapredownload >/dev/null 2>&1
```

对已开启 SSH、已固化 ShellCrash 的开发版设备，自动 OTA 可能弹出升级提示或在固件升级后覆盖 `/etc` 下的改动。ShellCrash 菜单「8 工具」里也有「禁用自动更新」选项。

可选处理（需确认）：注释该行，或执行 ShellCrash 菜单中的禁用自动更新。

## 2. 建议关闭高频 logrotate 写闪存（优先级高）

1.2.7 默认每 2 分钟执行一次：

```cron
*/2 * * * * command -v logrotate >/dev/null && logrotate /etc/logrotate.conf
```

Snapshot 镜像化系统会把 `/data` 同步为系统镜像，高频日志轮转会放大镜像写入与闪存磨损。ShellCrash 官方 `starts/snapshot_init.sh` 的 `auto_clean` 已主动注释 `/logrotate` 与 `/sec_cfg_bak` 两行，并停用 `stat_points` 服务、清理 `/data/usr/log`。

可选处理（需确认）：按官方 `snapshot_init.sh auto_clean` 的方式注释这两行并停用 `stat_points`。

## 3. 其余可裁剪的小米后台任务（按需）

| 任务 | 频率 | 影响 | 建议 |
| --- | --- | --- | --- |
| `sp_check.sh` | 每 5 分钟 | 统计/上报 | 可注释，不影响路由与代理 |
| `startscene_crontab.lua` | 每 1 分钟 | 场景检测 | 无场景自动化需求可注释 |
| `mobile_accel.sh check` | 每 3 分钟 | 手游加速检测 | 不用手游加速可注释 |
| `ntpsetclock` | 每 15 分钟 | 校时 | **保留**，证书校验依赖时间准确 |

## 4. 防火墙与转发模式

1.2.7 rootfs **只有 iptables**（`/usr/sbin/iptables -> xtables-multi`），没有 `nft`，因此 ShellCrash 会正确选择 `firewall_mod=iptables`。

若使用 **Tproxy** 模式，`/etc/init.d/qca-nss-ecm` 的 `net.bridge.bridge-nf-call-iptables` 会影响透明代理；ShellCrash 官方 `snapshot_init.sh tproxyfix` 已处理该项。可在管理页「运行状态」或 `panel/check.sh` 中看到是否命中。

## 5. TUN 模式依赖 tun.ko

1.2.7 原生模块目录没有 `tun.ko`。ShellCrash 官方 `snapshot_init.sh tunfix` 会在 `/tmp` 建立 overlay 并链接 `$CRASHDIR/tools/tun.ko`。若使用 TUN 入站模式，请确认 ShellCrash 已完成 tunfix；纯管理页接入不会改动模块目录。

## 6. SSH 固化与开发版通道

1.2.7 `/usr/share/xiaoqiang/xiaoqiang_version` 中 `CHANNEL 'stable'`，而 `/etc/init.d/dropbear` 在 `channel=release` 时不会正常开启 SSH。开发版开启 SSH 的核心是把 `CHANNEL` 设为 `debug` 并设置 `nvram set ssh_en=1`。ShellCrash 官方 `snapshot_init.sh autoSSH` 已实现软固化（含 host key 与 authorized_keys 软链到 `/data`），可优先使用。

## 7. Snapshot 写入与日志控制

- 持久配置与脚本放 `/data`，临时缓存与日志优先放 `/tmp`，减少镜像同步与 flash 写入。
- 管理页操作日志在 `$C/panel/actions.log`，网页「查看日志 → 清空面板日志」可手动清理；ShellCrash 自身日志受其 `logger.sh` 行数上限约束。
- 不要在 `/data` 下高频写入大文件（例如下载完整订阅原文），本面板只把订阅列表存于 `providers.cfg`，由官方流程生成最终配置。

## 8. DNS 与 53 端口

1.2.7 自带 `dnsmasq` 监听 53。ShellCrash 的 `mix` / `route` / `redir_host` 模式通过 iptables 将 DNS 劫持到内核端口；若出现 DNS 循环或解析异常，可：

- 在网页「设置 DNS」中调整 `dns_redir_port`；
- 或按官方 `libs/get_config.sh` 的逻辑，在 127.0.0.1:53 已被占用时将 `dns_nameserver` 设为 `127.0.0.1`；
- 网页 DNS 表单已支持 IPv4/IPv6 列表与 `https://` DoH 地址。

## 9. 内核与硬件兼容边界

AX6S / RB03 为 Cortex-A53（ARMv8.0）、Linux 4.4.198。官方 update 分支中最新的 Mihomo（Go 1.27 构建）在 QEMU `cortex-a53` 下无法启动，属于上游二进制与老内核的兼容边界，而非管理页问题。

- 优先使用 **sing-box ARM64**（已在 QEMU 下验证通过）；
- 切换到 Mihomo 时，安装阶段会执行真实二进制的版本与配置自检，不兼容的内核会被拒绝并自动回滚，不会破坏现有代理。

## 10. 定时任务生效确认

ShellCrash 官方 `libs/set_cron.sh` 通过 `crontab` 写入定时任务（订阅定时更新等）。在 Snapshot 系统上应确认 `/data/etc/crontabs/root` 存在且 `crontab -l` 能看到 ShellCrash 的任务，否则重启后定时更新会丢失。`sh panel/check.sh` 会检查该前提。

## 11. 低内存保护（128 MB RAM）

AX6S / RB03 内存只有 128 MB，1.2.7 原厂 `/etc/sysctl.conf` 中有几项对小内存设备不友好的默认值。`tools/optimize_127.sh --apply` 已包含以下**可回滚**的内存优化：

| 项目 | 原值 | 优化值 | 原因与收益 |
| --- | --- | --- | --- |
| `vm.panic_on_oom` | `2` | `0` | **最关键**：原值在内存耗尽时直接整机 panic 重启（3 秒后重启，表现为路由器失联）；改为 `0` 后由 OOM killer 只终止占内存最大的进程（通常是 `CrashCore`），保住 SSH、路由与 Web 管理 |
| `net.netfilter.nf_conntrack_max` | `16384` | `8192` | 连接跟踪表减半，约省 2–3 MB；家庭场景足够 |
| `net.ipv4.tcp_max_tw_buckets` | `40960` | `8192` | TIME_WAIT 桶收缩，约省 2–3 MB |
| `topomon` / `trafficd` / `xq_info_sync_mqtt` | 开机自启 | **必须保留** | `topomon` 提供管理页的终端设备列表与连接数，`trafficd` 提供流量统计，`xq_info_sync_mqtt` 提供云端状态同步；停用会导致首页「连接数 / 设备数量」消失，故不做停用优化 |

保留小米原厂调优的 `vm.min_free_kbytes`、`vm.extra_free_kbytes`、`vm.swappiness`、`vm.vfs_cache_pressure` 不动，避免破坏系统 reclaim 策略。`/etc/init.d/sysctl` 开机先应用 `apply_defaults`，再加载 `/etc/sysctl.conf`（优先级最高），因此写入 `/etc/sysctl.conf` 可持久生效。

执行 `sh tools/optimize_127.sh --check` 可只读查看当前 MemTotal / MemAvailable、三项 sysctl、三个服务状态以及 **RSS 占用最高的 8 个进程**；`--rollback` 会恢复 `/etc/sysctl.conf` 与原本启用的服务。

### ShellCrash 侧的内存建议（不改本体）

- **优先使用 sing-box 内核**：Go 运行时开销通常低于 Mihomo，适合 128 MB 设备；网页「切换内核」即可操作。
- **不要开启 ShellCrash 的「小内存模式」**：官方 `menus/8_tools.sh` 的该模式会把内核与数据库文件放到 `/tmp`（tmpfs，直接占 RAM），在内存紧张时反而加剧压力。
- **避免加载全量 GeoSite 规则**：使用精简的 `cn.srs` / `cn.mrs` 即可。
- **管理页本身无常驻进程**：`panel/` 只在打开网页或执行操作时短暂运行 Lua/CGI 与 `bridge.sh`，内存开销主要来自 ShellCrash 内核与系统服务。
