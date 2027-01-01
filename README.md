# AX6S · ShellCrash 管理页接入与 1.2.7 优化

面向 **已安装 ShellCrash** 的 Redmi AX6S / RB03（MiWiFi 开发版 1.2.7，Linux 4.4.198，aarch64，Snapshot 系统）。

本仓库**不安装、不重装、不补丁、不接管 ShellCrash 本体**，也不改动开机启动、守护进程与内核。只做两件事：

1. 在小米路由器管理页加入「ShellCrash」菜单和网页，对接你已装好的 ShellCrash；
2. 提供可回滚的 MiWiFi 开发版 1.2.7 系统优化脚本。

## 网页功能

| 功能 | 对接方式 |
| --- | --- |
| 切换节点 | 读取内核 `/proxies`，调用控制接口 `PUT /proxies/{组}` 实时切换 |
| 更新订阅 | 编辑官方 `configs/providers.cfg`，调用官方订阅生成流程与 `start.sh restart` |
| 切换内核 | 修改官方 `ShellCrash.cfg` 的 `crashcore`，调用 `start.sh restart`，失败自动回滚 |
| 设置 DNS | 修改官方 DNS 项（含 DoH）并重启，失败自动回滚 |
| 查看日志 | ShellCrash 日志与面板操作日志，可清空面板日志 |
| 运行状态 | 进程 PID、内核类型/版本、控制接口、内存、运行时间、工具版本 |

写操作先备份官方配置、白名单校验、调用官方入口，失败自动恢复原配置。沿用小米管理页登录会话，POST 另需面板 CSRF token，API secret 只留在后端。

## 一键使用（SSH 直接拉取，无需上传文件）

在已开启 SSH、已安装 ShellCrash 的 AX6S 上执行一行：

```sh
curl -fsSL https://gcore.jsdelivr.net/gh/llliillliii/ax6s-shellcrash-panel@main/setup.sh | sh
```

它会自动检查环境、拉取精简包、执行 1.2.7 优化并接入管理页，临时文件用完即删。整个流程只访问 jsDelivr CDN，不直连 raw.githubusercontent.com（国内常被 TLS 重置）。`setup.sh` 会先试 `gcore.jsdelivr.net`，再试 `cdn.jsdelivr.net`（部分家宽会被 TLS 重置）；若两者都不通，把主命令里的域名换成其他可用节点，或用 `PANEL_BASE=<你的镜像地址>` 指定。若 CDN 上 `@main` 还是旧缓存，可用 `PANEL_REF=<提交号>` 固定版本。

只读检查 / 一键卸载并回滚：

```sh
curl -fsSL https://gcore.jsdelivr.net/gh/llliillliii/ax6s-shellcrash-panel@main/setup.sh | sh -s -- --check
curl -fsSL https://gcore.jsdelivr.net/gh/llliillliii/ax6s-shellcrash-panel@main/setup.sh | sh -s -- --uninstall
```

登录小米管理页（默认 `192.168.31.1`），点击顶部 **ShellCrash** 菜单。安装后本地也保留了卸载与回滚脚本，不再需要联网：

```sh
sh /data/ShellCrash/panel/uninstall.sh                # 只移除管理页，ShellCrash 不受影响
sh /data/ax6s-opt/optimize_127.sh --rollback          # 回滚 1.2.7 优化
```

> **只读根目录说明**：1.2.7 的 `/usr` 是只读 squashfs，不能直接写入 LuCI 文件。`panel/install.sh` 会自动把 LuCI `controller`/`view` 复制到 `/data/ShellCrash/panel/luci`，再用 `mount -o bind` 覆盖挂载后写入页面；重启后由 `/data/auto_start.sh` 自动恢复挂载（依赖已安装的 ShellCrash 开机脚本）。`--uninstall` 会卸载覆盖挂载并清理这些副本。

## 分步骤（可选）

```sh
sh tools/optimize_127.sh --check      # 只读检查 1.2.7 优化项，不做任何修改
sh tools/optimize_127.sh --apply      # 执行 1.2.7 优化（自动备份，可回滚）
sh panel/check.sh                     # 只读探测已安装的 ShellCrash 与接入状态
sh panel/install.sh                   # 仅注入管理页菜单与页面
```

若 ShellCrash 不在默认的 `/data/ShellCrash`，可用 `SC_CRASHDIR=<目录>` 指定；卸载与检查同样支持该变量。

> 更新订阅、切换内核、保存 DNS 都会触发一次 ShellCrash 服务重启，当前代理会短暂中断；若官方生成或重启失败，脚本会自动恢复原配置与原内核。

## 1.2.7 优化说明

`tools/optimize_127.sh` 只做可逆的系统级优化：

- 注释 OTA 自动检查、高频 logrotate、统计类 cron，保留校时；停用 `stat_points` 服务；
- **低内存保护**：将 `vm.panic_on_oom` 从 `2`（OOM 直接整机重启）改为 `0`（只终止最大内存进程，保住路由与 SSH）；收缩 conntrack/TIME_WAIT 表。**不停用** `topomon`、`trafficd`、`xq_info_sync_mqtt`：管理页的终端设备数量、连接数与流量统计依赖它们；
- `--check` 只读显示内存余量、sysctl 状态与占用内存最高的进程；
- **重启持久化**：Snapshot 系统的 `/etc` 可能不持久，sysctl 设置同时写入 `/data/ax6s-opt/`，并由 `/data/auto_start.sh` 在开机时重新应用。

全部变更前自动备份到 `/data/ax6s-opt/backup/`，随时可 `--rollback`。ShellCrash 侧建议与详细依据见 [1.2.7 优化建议](docs/optimize-127.md) 第 11 节。

详细依据与其余可选优化（防火墙/TUN、SSH 固化、Snapshot 写入、DNS 与内核兼容边界）见 [1.2.7 优化建议](docs/optimize-127.md)。

## 验证与许可

`python3 -m unittest discover -s tests -p 'test_*.py'` 覆盖探测不泄露 secret、DNS/订阅/内核白名单与失败回滚、CGI POST 契约、菜单注入幂等、卸载清理与 1.2.7 优化脚本的幂等/回滚；全部 `sh -n`、`luac5.1 -p`、`shellcheck -S error`、`node --check` 通过。

许可声明见 [LICENSE](LICENSE) 与 [NOTICE](NOTICE)。仓库不含订阅、密码、设备身份或运行配置。
