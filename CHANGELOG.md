# 变更记录

## v2.0.6 — 2027-01-01

修复停用系统服务导致管理页「设备数量 / 连接数」消失的问题。

- `optimize_127.sh` 不再停用 `topomon`、`trafficd`、`xq_info_sync_mqtt`（`topomon` 是小米管理页终端列表与连接数的来源）；只保留 sysctl、conntrack/TW 与 crontab 优化。
- 新增旧版迁移：检测到旧 `boot.sh` 仍停用服务时，自动重新 `enable`/`start` 并重写 `boot.sh`，同时保留原始备份与回滚点。
- `--check` 对未启用的服务提示「需恢复」；新增对应单元测试，共 25 项通过。
- 修复管理页「切换节点」报 `g.options.map is not a function`：Lua cjson 会把空数组/空表编码成 `{}`，前端新增 `arr()` 统一容错，后端不再输出空的 `options` 字段。

## v2.0.5 — 2027-01-01

- 一键入口优先使用 `gcore.jsdelivr.net`（部分家宽对 `cdn.jsdelivr.net` 报 TLS `SSL_ERROR_SYSCALL`），并保留另一个域名作为回退。
- `setup.sh` 固定提交版本拉取（`PANEL_REF` 可覆盖），避免 jsDelivr `@main` 缓存造成新旧文件混用；README 同步更新。

## v2.0.4 — 2027-01-01

修复 1.2.7 只读 `/usr`（squashfs）导致管理页接入失败的问题，并让 1.2.7 内存优化在重启后持续生效。

- 新增 `panel/luci-overlay.sh`：把 LuCI `controller`/`view` 复制到 `/data/ShellCrash/panel/luci` 后用 `mount -o bind` 覆盖，支持 `setup/ensure/remove/status`；写入失败（`Read-only file system`）时自动启用。
- 开机由 `/data/auto_start.sh` 调用 `luci-overlay.sh ensure` 自动恢复挂载，不修改只读原始文件；`panel/uninstall.sh` 会卸载挂载并清理副本与钩子。
- `optimize_127.sh` 将 sysctl 与服务停用状态额外持久化到 `/data/ax6s-opt/`，并写 `/data/ax6s-opt/boot.sh` 由 `/data/auto_start.sh` 开机重放，避免 Snapshot 系统 `/etc` 不持久导致重启丢失。
- `setup.sh` 把优化脚本保留在固定路径 `/data/ax6s-opt/optimize_127.sh`：即使后续管理页安装失败也能本地重跑或回滚。
- `panel/check.sh` 增加覆盖挂载与开机钩子状态检查；新增 4 项 overlay 单元测试，共 24 项测试通过。

## v2.0.3 — 2027-01-01

一键入口改为纯 jsDelivr CDN 逐文件拉取，解决国内 `raw.githubusercontent.com` TLS 连接失败问题。

- `setup.sh` 不再依赖 raw.githubusercontent.com / codeload.github.com；仅下载 13 个运行时必需文件，自动依次尝试 `cdn.jsdelivr.net` 与 `gcore.jsdelivr.net`，支持 `PANEL_BASE` 自定义镜像。
- 更新 README 与一键入口契约测试。

## v2.0.2 — 2027-01-01

新增面向 128 MB 内存的低内存保护选项，全部可回滚。

- `vm.panic_on_oom` 由 `2` 改为 `0`：避免 OOM 时整机 panic 重启，改为仅终止最大内存进程（通常 CrashCore），保住 SSH 与路由。
- `net.netfilter.nf_conntrack_max` `16384→8192`、`net.ipv4.tcp_max_tw_buckets` `40960→8192`，降低连接跟踪内存占用。
- 停用非核心常驻服务 `topomon`、`xq_info_sync_mqtt`、`trafficd`（保留 Wi-Fi/DHCP/DNS/防火墙/代理）。
- `--check` 增加 MemTotal/MemAvailable、sysctl 状态与 RSS 占用前 8 进程只读诊断；`--rollback` 恢复 sysctl 与原本启用的服务。
- 更新 [1.2.7 优化建议](docs/optimize-127.md) 第 11 节，说明 ShellCrash 侧内存建议（优先 sing-box、不开官方「小内存模式」）。

## v2.0.1 — 2027-01-01

新增 SSH 一行拉取即装入口 `setup.sh`，无需手动上传文件到路由器。

- `curl -fsSL https://cdn.jsdelivr.net/gh/llliillliii/ax6s-shellcrash-panel@main/setup.sh | sh` 自动检查环境、拉取精简包、执行 1.2.7 优化并接入管理页。
- 支持 `--check` 只读检查与 `--uninstall` 一键卸载并回滚；`panel/install.sh` 同时在 `/data/ShellCrash/panel/` 保留本地优化脚本以便离线回滚。
- 新增 3 项一键入口契约测试，共 20 项测试通过。

## v2.0.0 — 2027-01-01

精简为纯接入仓库：只保留已安装 ShellCrash 的小米管理页接入与 MiWiFi 开发版 1.2.7 优化，移除完整部署 ShellCrash 的适配层、内核/工具更新、离线工具包、旧面板与刷机包相关文件。

- 保留 `panel/` 纯管理页接入包与 `tools/optimize_127.sh` 在线优化脚本，以及 [1.2.7 优化建议](docs/optimize-127.md)。
- 重写 README、NOTICE 与测试套件，仅保留接入层与 1.2.7 优化相关测试。

## v1.2.1 — 2027-01-01

管理页接入包 bug 审计与 1.2.7 运行优化建议。

- **修复致命 POST 契约 bug**：前端改用 `application/x-www-form-urlencoded` + `payload` 字段，后端同时兼容原始 JSON body；此前 1.2.7 LuCI 的 `formvalue()` 不解析 JSON，导致网页所有写操作返回 400。
- 修复订阅生成失败被 `|| true` 吞掉的问题：按官方成功/失败标记与目标配置文件判定，失败自动恢复原 `providers.cfg` 且不重启服务。
- 修复 `pending.env` 被直接 source 的安全隐患，改为逐行解析后再白名单校验；`cfg_set` 兼容带前导空格的官方配置行；DNS 白名单支持官方 DoH `https://` 地址。
- 修复后台任务异常退出导致 `busy` 锁永久不释放的问题（180 秒超时自动清理），并在非法参数提前退出时清理锁。
- 修复自定义 `SC_CRASHDIR` / `SC_TMPDIR` 路径不一致：`detect.sh` 优先读取官方 `configs/command.env`，安装时一次性重定位全部路径；运行时间按实测 `CLK_TCK` 计算。
- 补齐 iframe 高度自适应、未知内核类型下拉兼容；`panel/check.sh` 增加 1.2.7 环境与优化风险只读诊断。
- 新增文档 [1.2.7 优化建议](docs/optimize-127.md) 与 CGI POST 契约、订阅生成成功/失败、DoH 白名单、锁超时等回归测试。

## v1.2.0 — 2027-01-01

新增独立的小米管理页接入包 `panel/`，面向已安装 ShellCrash 的设备，不接管本体、启动、守护或内核。

- 只读探测 `panel/check.sh` 与 `panel/backend/detect.sh`：识别官方原版与 AX6S 适配版布局，输出端口、内核、脚本版本，不泄露 API secret。
- 网页实现 6 项操作：切换节点（内核 `/proxies` 接口）、更新订阅（官方 `providers.cfg` + 生成流程）、切换内核、设置 DNS、查看日志、运行状态。
- 写操作统一白名单校验、配置备份、调用官方 `start.sh restart`、失败自动回滚，并记录 `actions.log`。
- 菜单注入幂等且兼容旧入口替换；`panel/uninstall.sh` 只移除管理页。
