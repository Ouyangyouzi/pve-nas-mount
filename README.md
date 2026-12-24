# pve-nas-mount

Proxmox VE 的 NFS / SMB 挂载图形化管理插件。把"改 `/etc/fstab` + `mount` + `pct set -mpN`"这套命令行操作搬进 PVE 网页界面，并且**升级 PVE 不会被覆盖**。

> 状态：**M1–M4 全部完成**：后端 + CLI + API、LXC 挂载点、前端图形界面（含注册为 PVE 存储）、`.deb` 打包 + 一键安装脚本 + GitHub Actions 自动发布，均已在真实 PVE 9.2.2 上验证，270 项本地单元测试通过。当前版本见 [VERSION](VERSION)（v1.1.4）。

## 安装

在 PVE 主机上以 root 执行一行命令（自动下载 GitHub Release 里的 `.deb`、校验 SHA256、用 apt 安装并处理依赖）：

```bash
curl -fsSL https://raw.githubusercontent.com/Ouyangyouzi/pve-nas-mount/main/install.sh | bash
```

指定版本 / 卸载：

```bash
curl -fsSL https://raw.githubusercontent.com/Ouyangyouzi/pve-nas-mount/main/install.sh | bash -s -- --version 1.0.0
curl -fsSL https://raw.githubusercontent.com/Ouyangyouzi/pve-nas-mount/main/install.sh | bash -s -- --uninstall
curl -fsSL https://raw.githubusercontent.com/Ouyangyouzi/pve-nas-mount/main/install.sh | bash -s -- --purge
```

安装完刷新 PVE 网页（Ctrl+F5）即可看到界面。也可以直接用 Release 里的 `.deb`：`apt-get install -y ./pve-nas-mount_1.0.0_all.deb`；本地从源码构建：`bash packaging/build-deb.sh`（产物在 `dist/`）。

卸载（`--uninstall`）会移除插件界面与 API，但**保留** `/etc/pve/priv/nas-mounts.json`、`/etc/nas-credentials/`、`/etc/fstab` 托管块和已注册的 PVE 存储；需要的话手动清理。

## 功能

- 任意修改 NFS 的服务器 / 导出路径，SMB 的服务器 / 共享名，挂载目录，挂载参数
- **可同时挂载多个 NFS 和多个 SMB**，服务器 IP 可以各不相同：每条挂载有独立的 ID、服务器、共享/导出、主机挂载目录、SMB 凭据、重试规则和可选 PVE 存储
- **虚拟机（QEMU）Virtiofs 共享**：在虚拟机「硬件 → 新增 → 挂载 NAS 到虚拟机（NFS / SMB → Virtiofs）」里选一条已挂载的 NAS（或现场新建 NFS/SMB 挂载），插件自动在 `/etc/pve/mapping/directory.cfg` 建目录映射 `nas-<id>` 并给虚拟机加上 `virtiofsN: dirid=nas-<id>`，Linux 虚拟机内 `mount -t virtiofs nas-<id> /mnt/<id>` 即可直接读写 NAS 目录；运行中的虚拟机会写入 pending 并提示重启，已共享过同一挂载时自动识别不重复添加，最多 10 个 Virtiofs 设备
- **注册为 PVE 存储**：每条挂载可勾选「PVE 存储」，自动在 `/etc/pve/storage.cfg` 写入对应的 `dir` 存储（可选内容类型：备份 / ISO / 容器模板 / 磁盘映像 / 容器根目录 / 片段 / 导入，可设共享），数据中心 → 存储 里直接可见可用；修改挂载目录、存储 ID 或关闭开关时自动同步，删除挂载时一并清理（只删插件自己建的条目）
- SMB 直接填用户名密码，保存前可点"测试认证"验证
- 添加时自动探测服务器上的导出路径（`showmount -e`）或共享（`smbclient -L`）
- 挂载规则可选：留空即默认快速失败（NFS `vers=4.2,rw,soft,timeo=15,retrans=2`，SMB 含 `soft`）/ 稳定（`hard`）/ 自动按需（`x-systemd.automount`），`_netdev`、`nofail` 独立开关
- **自动重试**：挂载失败的条目由 systemd timer 按配置的间隔、次数重试（指数退避），可在界面上调整
- 删除 / 卸载保护：被容器 `mpN` 引用的挂载目录不允许卸载或删除，并列出是哪个容器
- **LXC 绑定挂载点**：`mpN` 增删改，可下拉选已管理的 NAS 挂载或手填主机路径；自动占用最小空编号；正在运行的容器改完提示需重启
- 自动为绑定了 NAS 路径的容器生成 `pve-container@<vmid>.service.d/nas-mounts.conf`（`RequiresMountsFor=`），保证容器在 NFS/SMB 挂载之后才启动；没有引用时自动清理
- `/etc/fstab` 只修改插件自己的托管块（`# >>> pve-nas-plugin: <id> >>> ... # <<< pve-nas-plugin`），你手写的条目一个字节都不动
- 每次修改 fstab 前备份到 `/var/backups/pve-nas/`，并先通过 `findmnt --verify` 校验，失败自动回滚

## 图形界面用法

安装后刷新 PVE 网页（或重新登录）：

- **节点视图 → 磁盘 → NAS 挂载**：列表显示每个挂载的 ID、类型、服务器、导出/共享、主机目录、状态、使用量、PVE 存储；工具栏上有「新增 NFS 挂载」「新增 SMB 挂载」「刷新」「挂载」「卸载」「编辑」「删除」。可以无限添加多条，NFS 和 SMB 混用、指向不同 IP 都可以。
- **数据中心 → 存储 → 新增 → 「NAS 挂载：SMB / NFS（注册为 PVE 存储）」**：从 PVE 存储入口直接创建插件挂载，对话框里默认勾选「PVE 存储」，保存后挂载和 PVE 存储一起建好，列表自动刷新。
- **新增 / 编辑挂载对话框**：填服务器、导出路径或 SMB 共享、用户名 / 密码（SMB）、主机挂载目录、挂载参数，以及 `_netdev` / `nofail` / 自动挂载 / 自动重试（间隔、最大次数）；底部是「PVE 存储」区（存储 ID、是否共享、存储内容类型）。点**「扫描共享」**会列出服务器上的 NFS 导出或 SMB 共享（下拉可选），点**「测试连接」**在保存前验证。
- **虚拟机视图 → 硬件 → 新增 → 挂载 NAS 到虚拟机（NFS / SMB → Virtiofs）**：下拉选已挂载的 NAS（或点对话框里的「新建 NFS 挂载…」「新建 SMB 挂载…」现场创建），可选缓存策略（auto / always / metadata / never）和 direct-io，对话框里直接显示虚拟机内挂载命令；保存后自动创建 PVE 目录映射 `nas-<id>` 并给虚拟机添加 `virtiofsN`，虚拟机运行中则写入 pending 并询问是否重启。Linux 虚拟机内执行 `mount -t virtiofs nas-<id> /mnt/<id>` 即可访问（需要内核含 virtiofs 驱动，5.4+ 常见发行版自带；Windows 需 virtio-win 驱动）。
- **容器视图 → 资源 → 新增 → 挂载 NAS 到容器（NFS / SMB）**：下拉选择已配置的 NAS 挂载（或直接点对话框里的「新建 NFS 挂载…」「新建 SMB 挂载…」现场创建），填容器内路径和可选的 `mpN`，保存即写入容器的挂载点并自动生成 `RequiresMountsFor` 依赖；容器正在运行时提示是否立即重启。
- **新增 → 编辑挂载点（NAS / 绑定路径）**：修改已有绑定挂载点的容器内路径、只读、备份。
- 界面为中文 / 英文双语（跟随 PVE 语言自动切换）。

## 升级安全性

| 文件 | pve-manager 升级时 | 处理方式 |
|---|---|---|
| `/usr/share/pve-manager/index.html.tpl` | 被覆盖 | **dpkg trigger**（`interest-noawait /usr/share/pve-manager/index.html.tpl`、`js/pvemanagerlib.js`、`/usr/share/perl5/PVE/API2.pm`、`/usr/bin/perl`）在升级结束时自动运行 `pve-nas-patch --repair` 重插 `<script src="/pve2/js/pve-nas.js?ver=...">`；**systemd path unit** 作为第二道保险，监听这些文件变化后同样自动重打 |
| `/usr/share/perl5/PVE/API2.pm` | 被覆盖 | **完全不修改**。API 注册写在 perl sitelib 的 `PVE/API2.pm` 引导文件里，它先加载原版再追加注册；perl 大版本升级导致 sitelib 路径变化时，触发器/`--repair` 会按当前 `$Config{sitelib}` 重新安装引导文件 |
| `/usr/share/perl5/PVE/NasMount.pm` 等新文件、`/usr/share/pve-manager/js/pve-nas.js`、systemd 单元 | 不受影响 | 由 `.deb` 拥有，不属于任何 PVE 包 |
| `/etc/pve/priv/nas-mounts.json`、`/etc/fstab` 托管块、`/etc/nas-credentials/`、`/etc/pve/storage.cfg` 里的存储、`pve-container@*.d/`、`/etc/pve/mapping/directory.cfg` 里的目录映射、虚拟机配置里的 `virtiofsN` | 不受影响 | 插件自己的数据（都在 `/etc/pve` 或 `/etc` 中，升级 PVE 不会动） |

## 架构

```
浏览器 ExtJS (frontend/pve-nas.js)
   │  PVE 自带 ticket / CSRF / RBAC
   ▼
pveproxy ── /api2/json/nas/{node}/...
   │        PVE::API2::NasMount  ← 引导文件注册到 PVE::API2
   ▼
PVE::NasMount（核心库）
   ├─ /etc/pve/priv/nas-mounts.json      定义（含 SMB 凭据，root 0600）
   ├─ /etc/nas-credentials/<id>.cred     mount.cifs 用的凭据文件
   ├─ /etc/fstab 托管块                  每个启用条目一个块
   ├─ /run/pve-nas/state.json            重试计数 / 暂停标记
   ├─ PVE::NasMount::LXC                 容器 mpN + RequiresMountsFor drop-in
   ├─ PVE::NasMount::PVEStorage          可选：/etc/pve/storage.cfg 目录存储同步
   └─ mount / umount / showmount / smbclient / pct
```

### 仓库结构

```
VERSION                              发布版本号（控制 .deb 版本与 tag）
install.sh                           一键安装 / 卸载脚本（从 GitHub Release 下载 .deb）
packaging/build-deb.sh               用 dpkg-deb 从仓库直接构建 .deb（不需要 debhelper）
packaging/debian/                    control 模板、postinst、prerm、postrm、dpkg triggers
backend/PVE/NasMount.pm              核心库（配置、fstab、凭据、重试）
backend/PVE/NasMount/LXC.pm          LXC 挂载点（mpN）与容器启动依赖
backend/PVE/NasMount/PVEStorage.pm   挂载注册为 PVE 存储（/etc/pve/storage.cfg）
backend/PVE/NasMount/QEMU.pm         虚拟机 Virtiofs 共享（目录映射 + virtiofsN）
backend/PVE/API2/NasMount.pm         REST API
backend/bootstrap/PVE/API2.pm        安装到 perl sitelib 的引导文件（不改原版 API2.pm）
sbin/pve-nas                         命令行工具
patch/pve-nas-patch                  幂等安装 / --repair 重打补丁 / --unpatch
systemd/pve-nas-reconcile.{service,timer}   自动重试（每 15 秒）
systemd/pve-nas-patch.{service,path}        pve-manager / perl 升级后自动重打补丁
frontend/pve-nas.js                  前端：节点「NAS 挂载」+ 容器挂载点 + 数据中心存储入口
ci/check-anchors.sh                  锚点检查（CI 每周抓取 pve-manager 源码核对）
.github/workflows/anchor-check.yml   CI：单元测试 + 锚点监控 + 构建 .deb
.github/workflows/release.yml        tag v* 时构建 .deb 并创建 GitHub Release
t/unit-test.pl                       离线单元测试（270 项，无需 PVE 主机）
```

## REST API

统一前缀 `/api2/json/nas/{node}`，需要节点级 `Sys.Modify`（读取接受 `Sys.Audit`）。

| 方法 | 路径 | 说明 |
|---|---|---|
| GET | `/mounts` | 列表 + 运行状态（是否挂载、来源、容量、重试次数、最后错误） |
| POST | `/mounts` | 新建定义并立即应用（挂载失败会保存配置并返回 `warning`） |
| PUT | `/mounts/{id}` | 修改（服务器/导出/共享/目录/参数/重试规则/凭据），自动卸载旧来源并挂载新来源 |
| DELETE | `/mounts/{id}` | 删除（要求已卸载、无容器引用） |
| POST | `/mounts/{id}/mount` | 立即挂载（同时清除手动卸载的暂停标记） |
| POST | `/mounts/{id}/unmount` | 立即卸载（并暂停自动重试） |
| POST | `/discover` | 列出 NFS 导出或 SMB 共享 |
| POST | `/test` | 连通性 / 凭据测试，不落盘；带 `id` 时可复用已存密码 |
| POST | `/reconcile` | 立即执行一轮重试 |
| GET | `/lxc/{vmid}/mountpoints` | 列出容器挂载点，标注哪些来自插件管理的挂载、源是否已挂载 |
| POST | `/lxc/{vmid}/mountpoints` | 新增或替换 `mpN`：`id`（插件挂载点）或 `source`（主机路径）+ `target`（容器内路径）+ 可选 `mp`、`ro`、`backup` |
| DELETE | `/lxc/{vmid}/mountpoints/{mp}` | 删除容器挂载点 |
| POST | `/qemu/{vmid}/virtiofs` | 把插件管理的挂载共享给虚拟机（Virtiofs）：`id`（挂载点 ID）+ 可选 `cache`（`auto`/`always`/`metadata`/`never`）、`direct_io`。自动创建/复用目录映射 `nas-<id>`（`/etc/pve/mapping/directory.cfg`）并添加/更新 `virtiofsN`；已存在同一共享时返回 `already: 1`；运行中的虚拟机写入 pending 并返回 `restart_required: 1` |

新建 NFS 示例：

```bash
curl -sk -b "PVEAuthCookie=$TICKET" -H "CSRFPreventionToken: $CSRF" \
  -X POST "https://127.0.0.1:8006/api2/json/nas/pve/mounts" \
  -d id=nas -d type=nfs -d server=11.11.11.9 -d export=/export/nas-nfs -d target=/mnt/nas
```

字段：`id`（`[a-z][a-z0-9_-]{0,20}`）、`type`（`nfs`/`cifs`）、`server`、`export`（NFS）、`share`（SMB）、`target`、`options`、`enabled`、`netdev`、`nofail`、`automount`、`username`/`password`/`domain`、`retry_enabled`、`retry_interval`（5–3600 秒）、`retry_max`（0 = 无限）、`comment`，以及 PVE 存储相关：`pve_storage`（0/1）、`storage_id`（默认同挂载 ID）、`storage_content`（逗号分隔，可选 `backup,iso,vztmpl,images,rootdir,snippets,import`，默认 `backup,iso,vztmpl,import`）、`storage_path`（可选，默认空 = 跟随挂载目录；填写时必须是挂载目录下的子目录，例如 `/mnt/nas/pve`）、`storage_shared`（0/1）。

`options` 只接受 `key` 或 `key=value`（字母数字与 `_ . - : / @ + =`），`credentials`、`_netdev`、`nofail`、`x-systemd.*` 由插件管理，不允许手填。

## CLI

```
pve-nas list [--json]
pve-nas set <id> '<json>'      # 新建或修改
pve-nas delete <id>
pve-nas mount <id> | unmount <id>
pve-nas apply                  # 按配置重写 fstab 与凭据文件
pve-nas reconcile              # 跑一轮自动重试（timer 调用的就是它）
pve-nas test nfs 11.11.11.9 export=/export/nas-nfs
pve-nas lxc list 106
pve-nas lxc add 106 id=nas target=/mnt/nas
pve-nas lxc del 106 mp2
```

## 挂载规则（重试）

每条挂载有独立的重试策略：

- 自动挂载失败后，`pve-nas-reconcile.timer` 每 15 秒唤醒一次 `pve-nas reconcile`
- 每个条目按 `retry_interval` 起步，失败次数翻倍退避，上限 900 秒
- `retry_max` 次后放弃（`gaveup`），修改配置或手动挂载会清零
- 手动"卸载"会把该条目标记为 `paused`，不再自动重挂，点"挂载"或修改配置后恢复
- 挂载成功（包括开机 fstab 自动挂上的）自动清空失败计数

## 本地测试

```bash
perl t/unit-test.pl
```

用 `t/lib/PVE/Tools.pm` 把文件系统和外部命令换成内存假实现，覆盖校验、fstab 渲染/冲突检测、创建/改导出路径/卸载/删除、SMB 凭据、重试退避与放弃、容器引用保护，以及 LXC 挂载点的增删改、自动编号、重复绑定拒绝、`RequiresMountsFor` drop-in 生成与清理等 270 项断言（含挂载注册为 PVE 存储的创建/更新/改名/冲突/禁用/删除测试，以及虚拟机 Virtiofs 的目录映射创建/复用/改名/pending 处理/冲突与上限测试）。无需 PVE 主机。

## 许可证

AGPL-3.0-or-later，见 [LICENSE](LICENSE)。

## 实测记录（PVE 9.2.2 测试节点）

M1–M5 已在测试机（PVE 9.2.2，perl 5.40.1，单节点 `pve`）用真实 NFS / SMB / LXC 与浏览器界面验证：

- `pve-nas-patch --no-restart`：安装、API 注册自检、前端锚点自检、`pvesh get /nas/pve/mounts` 自检全部通过
- `pvesh` 与真实 HTTPS（pveproxy + CSRF）两条路径都验证了：`GET/POST/PUT/DELETE /mounts`、`mount`、`unmount`、`discover`（NFS 与 SMB）、`test`、`reconcile`
- NFS：创建 → 写入 `/etc/fstab` 托管块 → 挂载 nfs4 → 列表显示挂载状态与容量 → 改导出路径 → 卸载 → 删除，全程通过
- **M3 图形界面**（PVE 9.2.2 / ExtJS 7，Edge 实测）：
  - 节点视图「磁盘 → NAS 挂载」标签页正常打开，列表显示已挂载 SMB 的容量与状态
  - 「新增 SMB 挂载」对话框里填 `10.10.10.8` + 用户名 `fannas` + 密码，点「扫描共享」列出 7 个共享（isos / mswu / strm / zx-pool / nvr / nas-nfs / pve）并可下拉选择；「测试连接」返回“认证成功，共享 nvr 存在”；保存后主机 `/mnt/nvr` 成功挂载 `//10.10.10.8/nvr`（932G，含 `easynvr_rec`）
  - 容器 CT 100「资源 → 新增 → 挂载 NAS 到容器（NFS / SMB）」选择 `smb-nvr`，容器内路径 `/mnt/nvr`，自动分配 `mp0: /mnt/nvr,mp=/mnt/nvr,backup=0`，并生成 `pve-container@100.service.d/nas-mounts.conf`（`RequiresMountsFor=/mnt/nvr`）；启动 CT 100 后容器内 `df -h /mnt/nvr` 与 `ls /mnt/nvr` 都看到 NAS 共享
- **多挂载 + 注册为 PVE 存储**（M4 期间实测）：
  - 同时存在 3 条挂载：`nfs-nvr`（NFS `11.11.11.9:/nvr` → `/mnt/nfs-nvr`）、`smb-isos`（SMB `//10.10.10.8/isos` → `/mnt/isos`）、`smb-nvr`（SMB `//10.10.10.8/nvr` → `/mnt/nvr`），两条 SMB 来自同一服务器不同共享、NFS 来自另一台服务器，全部同时挂载正常（`pve-nas list`、节点「NAS 挂载」列表、`mount` 输出均正确）
  - 数据中心 → 存储 → 新增 菜单顶部出现「NAS 挂载：SMB（注册为 PVE 存储）」「NAS 挂载：NFS（注册为 PVE 存储）」；从该入口打开对话框默认勾选「PVE 存储」，扫描共享、保存后 `/etc/pve/storage.cfg` 自动写入 `dir: smb-isos`、`dir: nfs-nvr` 等条目（`path` 为挂载目录、`is_mountpoint 1`、内容类型可选），数据中心存储列表与左侧资源树立刻出现对应存储，pvestatd 正常激活并在共享上创建 `dump/import/template` 子目录
  - 修改挂载目录 / 存储 ID、关闭「PVE 存储」开关、删除挂载时存储配置自动跟随；已存在且指向其它目录的同名存储只报 warning，不会被覆盖（单测 33 项覆盖这些分支）
- **M4 打包与升级恢复**（在测试机 Debian 13 / dpkg 1.22 上实测）：
  - `bash packaging/build-deb.sh` 构建 `pve-nas-mount_1.0.0_all.deb`（~33 KB）与 `SHA256SUMS`，`dpkg-deb -I/-c` 内容齐全
  - `dpkg -i` 安装：postinst 自动跑 `pve-nas-patch --repair` → 安装 sitelib bootstrap、往 `index.html.tpl` 插入脚本标签、启用 `pve-nas-reconcile.timer` 与 `pve-nas-patch.path`（单元文件在 `/usr/lib/systemd/system`）、重启 pvedaemon/pveproxy，pvesh 自检通过；原有挂载、fstab 托管块、存储配置全部保留
  - **dpkg trigger 实测**：删掉 `index.html.tpl` 里的插件标签模拟 pve-manager 升级覆盖 → `dpkg-trigger --no-await /usr/share/pve-manager/index.html.tpl` + `dpkg --triggers-only pve-nas-mount` → 插件标签自动恢复
  - **systemd path unit 实测**：`pve-nas-patch.path` 运行中再次删掉标签 → 约 2 秒内 `pve-nas-patch.service` 自动执行 `--repair`，标签恢复
  - `dpkg --remove pve-nas-mount`：prerm 清理 sitelib bootstrap 与脚本标签，包文件移除；`/etc/pve/priv/nas-mounts.json`、`/etc/nas-credentials/`、fstab 托管块、`/etc/pve/storage.cfg` 里的存储条目均保留
  - 用 GitHub Release 上的一行脚本重装：`curl -fsSL .../install.sh | bash` → 自动找到 v1.0.0、下载 `.deb`、`SHA256 checksum OK`、apt 安装（顺带修复了测试机原有的半截 dist-upgrade 依赖）、postinst 自检通过、`RC=0`
- **虚拟机 Virtiofs（VM 101 实测，Linux 停机状态）**：
  - 虚拟机「硬件 → 新增」菜单顶部出现「挂载 NAS 到虚拟机（NFS / SMB → Virtiofs）」（中文界面）；对话框列出 3 条已挂载 NAS，选 `smb-nvr` 后显示「虚拟机内挂载命令: mount -t virtiofs nas-smb-nvr /mnt/smb-nvr」
  - 保存后自动生成 `/etc/pve/mapping/directory.cfg`：`nas-smb-nvr` → `map node=pve,path=/mnt/nvr`、`description pve-nas-mount: smb-nvr`；VM 101 配置写入 `virtiofs0: dirid=nas-smb-nvr`，硬件列表出现 `Virtiofs (virtiofs0) = dirid=nas-smb-nvr`
  - 启动 VM 101 成功：QEMU 正常启动，`virtiofsd --shared-dir=/mnt/nvr --announce-submounts` 进程运行（PVE 自动为含 virtiofs 的虚拟机启用 shared memory backend）
  - 运行中再加 `nfs-nvr`：返回 `virtiofs1`、`pending: 1`、`restart_required: 1`，`[PENDING]` 写入 `virtiofs1: dirid=nas-nfs-nvr,cache=always`，运行中的虚拟机当前配置不变；`pvesh set /nodes/pve/qemu/101/config --revert virtiofs1` 可撤销待生效项；重复添加同一挂载返回 `already: 1` 不重复建设备
  - 测试后已撤销 `virtiofs1` 待生效项并删除测试用的 `nas-nfs-nvr` 映射，VM 101 恢复停止状态、保留 `virtiofs0` 共享；映射与 VM 配置均按节点列保留其它节点的映射条目
- **真实重启测试**（v1.0.0，2026-12-24 00:56，CT 100 运行中 + 3 条挂载全部在线）：
  - 00:56:38 发出重启；关机日志 00:56:41 开始：`/mnt/isos`、`/mnt/nfs-nvr` 立即卸载 → 00:56:48 CT 100 正常停止（4 秒）→ 同一秒 `/mnt/nvr` 卸载（`RequiresMountsFor=/mnt/nvr` 生效，容器先停、挂载后卸）→ 00:57:00 到达 `reboot.target`、`Journal stopped`。**关机全程约 22 秒，没有任何 stop job 超时、没有卡在关机界面**；只有 pvestatd 在卸载后打了三行 `unable to activate storage ... not mounted`（因为 `is_mountpoint=1`，属正常保护，避免往底层目录写数据）
  - 00:57:14 新系统启动（`Startup finished in 2.7s (kernel) + 21.8s (userspace) = 24.5s`）；00:57:24 `pve-nas-reconcile.timer` 与 `pve-nas-patch.path` 已启动；00:57:30 `smb-nvr`、`smb-isos` 自动挂载，00:57:33 `nfs-nvr` 自动挂载，00:57:34 pveproxy 就绪
  - 重启后：`pve-nas list` 三条全部 `mounted`；`pvesh get /nodes/pve/storage` 三个存储全部 `active:1, enabled:1`；`pve-nas-reconcile.service` 每 15–20 秒正常执行；`index.html.tpl` 脚本标签与 sitelib bootstrap 完好；网页「NAS 挂载」标签页与左侧存储树（nfs-nvr / smb-isos / smb-nvr）正常显示
  - 手动启动 CT 100 后容器内 `df -h /mnt/nvr` 为 `//10.10.10.8/nvr 932G`，`ls /mnt/nvr` 显示 `dump easynvr_rec import template`（CT 100 的 `onboot` 未开所以重启后不自动启动，配置里的 `mp0` 保持不变）
  - 说明：从公网通过隧道访问网页在重启后约 2 分钟才恢复，那是隧道/端口映射重连时间，主机本身 25 秒内已启动完成、挂载全部就绪
- **NAS 断联测试**（2026-12-24 13:18–13:25，用 nftables 丢弃 `10.10.10.8` 与 `11.11.11.9` 双向流量模拟 NAS 断网/无响应（比 NAS 断电更坏的黑洞场景），CT 100 运行中）：
  - **关机前断联**：13:18:53 触发重启 → `/mnt/isos`、`/mnt/nfs-nvr` 卸载在 systemd 默认 `TimeoutSec=90s` 后超时 → CT 100 因 `/mnt/nvr`（CIFS）上有活动进程，等待内核 `CIFS: ... has not responded in 180 seconds. Reconnecting...` → 13:21:42 容器退出、`/mnt/nvr` 卸载 → 13:21:44 关机完成。**没有永久卡死，但关机被拖到约 2 分 50 秒**（其中 90 秒是挂载点卸载超时与 CIFS 180 秒内核超时并行等待）；13:22:20 网页恢复，三个挂载与 PVE 存储自动恢复 `active`
  - **开机时 NAS 离线**（挂载前用早期 systemd 服务装好 nft 规则后重启）：CIFS 两个挂载各约 10 秒失败（`mount error(115)`），NFS 的 `mount.nfs` 停在 `rpc_wait_bit_killable`，但 **`nofail` 生效**：13:24:14 pveproxy 启动、13:24:17 到达 `multi-user.target`、13:24:18 网页可用（发出重启后 43 秒）；`pve-nas list` 三条全部 `unmounted`，`pvesm status` 三个存储 `inactive`（`is_mountpoint` 保护，不会误写本地目录）；13:25:05 解除断网后，`pve-nas-reconcile` 在 13:25:09（约 4 秒）自动重挂全部 3 条，存储恢复 `active`
  - 结论：NAS 断联会让 **关机**因卸载超时/容器 CIFS 内核超时被拖慢几分钟（不会卡死到无法重启），**开机**不受阻（挂载在后台失败，GUI 正常起来）；网络恢复后插件自动挂回。若想关机更快，可先停掉正在读写 NAS 的容器/虚拟机再关机（默认 NFS/CIFS 已用 `soft`，不要手动设 `hard`）
- **主 PVE 9.3.1 界面验证**（2026-12-24 13:50–13:55，`pve.fanfan528.top`）：
  - 数据中心 → 存储 → 新增 → 单击「NAS 挂载：NFS（注册为 PVE 存储）」后，「下一步」可用且点击后向导关闭、打开「新增 NFS 挂载」；双击「NAS 挂载：SMB」同样打开「新增 SMB 挂载」
  - 新「挂载策略」行显示「断线时：快速报错（推荐）」「协议：NFS 4.2（推荐）」（SMB 为 3.1.1）及中文说明；切换为「持续重试（可能卡住）」说明文字同步更新；勾选「高级：手动填写挂载参数」后自动预填 `vers=4.2,rw,hard,timeo=600,retrans=2`（SMB：`vers=3.1.1,iocharset=utf8,file_mode=0777,dir_mode=0777,soft`）且策略下拉禁用，取消后恢复预设；编辑已有挂载时预设参数自动映射，空 `options` 显示 `soft` 默认，未知参数保留为自定义模式
  - 弹窗高度 694px（NFS）/ 781px（SMB），990px 视口内完整显示底部的扫描、测试、保存按钮
- **v1.1.3 实测（主 PVE 9.3.1，2026-12-24 15:08–15:15）**：
  - `pve-nas set nvr` 对 `/export/nvr` + `vers=4.2` 自动探测：`/export/nvr` 失败后尝试 `/nvr` 成功，返回 `detected: {export: "/nvr", options: "vers=4.2,rw,soft,timeo=15,retrans=2"}` 和中文警告「已自动识别 NFS：导出 /nvr（NFS 4.2）」；`pve-nas list` 显示 `nvr nfs 11.11.11.9:/nvr /mnt/nvr mounted`，`/etc/fstab` 托管行更新为 `11.11.11.9:/nvr /mnt/nvr nfs vers=4.2,rw,soft,timeo=15,retrans=2,_netdev,nofail 0 0`
  - `pvesh create /nas/pve/test --type nfs --server 11.11.11.9 --export /export/nvr --options vers=4.2,...` 返回 `ok: 1`、`message: 连接成功，已自动识别 NFS：导出 /nvr（NFS 4.2）`、`detected` 字段，中文正常无乱码；网页编辑 `nvr` 点「测试连接」后状态栏显示中文提示并把导出路径自动更新为 `/nvr`
  - 存储内容复选框显示与 PVE 9.3 官方一致的「磁盘映像 / ISO 镜像 / 容器模板 / 备份 / 容器 / 配置片段 / 导入」；`storage_path` 自定义实测：临时挂载 `tmpstore`（target `/mnt/.pvenas-tmp`，storage_path `/mnt/.pvenas-tmp/pve`）在 `storage.cfg` 写入 `path /mnt/.pvenas-tmp/pve`、`is_mountpoint /mnt/.pvenas-tmp`，`pvesm status -storage tmpstore` 为 `active`；随后卸载、删除并清理临时目录，`storage.cfg`/`fstab` 无残留
- **v1.1.4 实测（主 PVE 9.3.1，NAS 重启后失效挂载恢复，2026-12-24 15:36–15:42）**：
  - NAS 重启后 `/mnt/nvr` 仍出现在 `/proc/mounts`（`11.11.11.9:/nvr nfs4`），但 `stat`/`ls` 返回 `Stale file handle`（errno 116）；CT 106（Docker，`mp0=/mnt/nas`、`mp1=/mnt/nvr`）启动报 `Script exited with status 116` / `Failed to run lxc.hook.pre-start for container "106"`，`pct status 106` 为 stopped
  - 升级到 v1.1.4 后，15:41:47 `pve-nas-reconcile` 日志输出 `nvr: 检测到失效挂载，已重新挂载 /mnt/nvr`；随后 `stat -c %d /mnt/nvr` 正常返回，`pct start 106` 成功，`pct status 106` 为 `running`；`pvesm status` 显示 `nas` 存储 `active`
  - 同一轮 `pvesh` 自检显示 `nas` 的 `storage_path=/mnt/nas/pve`、`storage.cfg` 写入 `path /mnt/nas/pve` 与 `is_mountpoint /mnt/nas`，存储正常 `active`
- SMB：空密码 / 匿名挂载被 NAS 以 `mount error(13)` 拒绝（NAS 需要真实凭据，属预期），失败信息原样回显且不会卡在密码提示；填入真实凭据后挂载成功
- LXC（CT 100）：`GET/POST/DELETE /lxc/100/mountpoints` 正确写入/删除 `/etc/pve/lxc/100.conf` 的 `mp0`，`RequiresMountsFor` drop-in 自动生成与清理，`pve-nas delete` 在容器引用时正确拒绝
- `pve-nas-reconcile.timer` 每 15 秒执行，日志正常

实测中修掉的问题（已在代码里）：

1. **`protected => 1`**：pveproxy 的 worker 以 `www-data` 运行，写 `/etc/fstab`、`/var/backups` 等 root 文件会 `Permission denied`。PVE 的机制是给需要 root 的 API 方法加 `protected => 1`，pveproxy 会自动把请求转发给本地 root 的 pvedaemon 执行。所有插件接口都已加上。
2. **`perl -T` 污点模式**：pvedaemon/pveproxy 带 `-T`，从配置文件读出的字符串是"污点"数据，传给 `exec` 会报 `Insecure dependency in exec`。`load_config`/`load_state` 统一做去污点处理，`run_cmd` 的参数也再兜一层。
3. **`PVE::Tools::run_command` 的 outfunc 逐行回调、不带换行符**：`showmount -e` 曾因此解析出空列表；`run_cmd` 现在每行补 `\n`，并改用 `eval` 而不是 `noerr` 以便拿到真实错误文本（`exit code 1`、`got signal`、超时等）。
4. **mount.cifs 凭据文件不能有空格**：`username = fannas` / `password = xxx` 这种写法 `smbclient -A` 能正常读，但内核 `mount.cifs` 不裁剪等号后的空格，空格的密码直接用 → `STATUS_LOGON_FAILURE` / `mount error(13)`。凭据文件已改为 `username=...` / `password=...`（`mount_mount` 挂载前也会重新生成凭据文件）。
5. **`Proxmox.Utils.API2Request` 的 URL 规则**：它会给不以 `/api2` 开头的 URL 自动加 `/api2/extjs` 前缀，并要求返回 `{success, data}` 包装；直接传 `/api2/json/...` 会因缺少 `success` 字段被判为失败（界面显示“未知错误”）。前端 API 调用统一用 `/nas/{node}/...`，Ext 数据源（grid store）才用 `/api2/json/nas/{node}/...` 并设 `pageSize: 0`（PVE 接口 schema 拒绝 `page/start/limit` 参数）。
6. **ExtJS 7 前端挂接**：`'use strict'` 与 `Ext.define({override})` 里的 `callParent` 在 PVE 9 的打包方式下会崩（`Cannot read properties of null (reading 'apply')`）；改为普通原型方法包装。节点标签页必须在 `PVE.panel.Config::insertNodes` 阶段注入（PVE 在该方法后 `delete me.items`，之后再 `me.add` 会报 `items` 未定义）。
7. **数据中心存储「新增」菜单的版本差异**：PVE 8.x / 9.2 的 `PVE.dc.StorageView` 是静态 `Ext.menu.Menu`（`initComponent` 里按 `PVE.Utils.storageSchema` 生成 `addMenuItems`），而 PVE 9.3 开发版改成了 `AddWizard` + `addActions()` 动作列表。前端两套都挂了钩子：9.2 往工具栏 Add 菜单头部插入两条菜单项，9.3+ 往动作列表头部插入对应 action 并拦截 `choose`/`select` 打开插件对话框。
8. **`options` 留空没有落到安全默认值**：之前新建 NFS 挂载时界面 `options` 留空会保存成空串，最终按内核默认 `hard,timeo=600,retrans=2` 挂载（不是界面提示里的 `soft,timeo=15,retrans=2`），NAS 断联时进程更容易长时间挂起。现在 NFS/CIFS 的空 `options` 一律回落到 `DEFAULT_NFS_OPTIONS` / `DEFAULT_CIFS_OPTIONS`（NFS 默认 `vers=4.2,rw,soft,timeo=15,retrans=2`，CIFS 默认含 `soft`），已补 2 条单元测试（共 270 项）；旧配置里 `options` 为空的条目重新保存一次即迁移到 `soft` 默认值。
9. **PVE 9.3.1「添加存储」向导点「下一步」没反应**：`PVE.storage.AddWizard.goNext()` 只处理原生 `type:*` / `setup:*` 条目，插件的 `pvenas:nfs` / `pvenas:cifs` 走到 `mountFlow()` 直接返回 `false`，`goNext()` 静默退出；只有双击/回车走 `choose` 事件才触发旧钩子。现在 `AddWizard.goNext` 也拦截这两个 id，直接关闭向导并打开插件对话框；单点选中后「下一步」可正常打开，双击/回车路径保留，同时移除了无效的 `select` 监听。
10. **挂载参数对普通用户不友好**：原对话框直接暴露 `vers=4.2,rw,soft,timeo=15,retrans=2` 之类的原始参数且需手填。现改为「挂载策略」：断线时选「快速报错（推荐）」或「持续重试（可能卡住）」，协议选 NFS 4.2/4.1/4.0/3/自动（SMB 3.1.1/3.0/2.1/自动），下方随时显示中文结果说明；默认无需接触原始参数。勾选「高级：手动填写挂载参数」才显示原始输入框并自动预填当前策略生成的参数；编辑已有挂载会识别预设并回显，未知参数保留在自定义模式。
11. **NFS 导出路径/版本自动识别（普通 NFS + OMV/mergerfs）**：`showmount -e` 列出的是 NFSv3 路径（如 `/export/nvr`），而 NFSv4 伪根路径通常是 `/nvr`，此前按默认 NFS 4.2 挂 `/export/nvr` 会被服务端回 `No such file or directory`。现在保存、测试连接、手动挂载和自动重试都会探测候选组合：先试配置的版本+路径，再试 NFSv4 去掉 `/export` 前缀的路径（以及 NFSv3 原路径 / 补 `/export` 前缀路径），用临时只读挂载验证后自动把可用的 `export` 与 `vers=` 写回配置和 fstab；例如 `/export/nvr` + NFS 4.2 自动改为 `/nvr` + NFS 4.2，若服务端只有 NFSv3 则自动落到 `vers=3`。探测只在导出不存在/权限类错误时继续，超时/不可达立即停止；服务端离线时保存保持原配置不变。测试连接现在会实际验证能否挂载，而不只是比对 `showmount` 列表。
12. **测试连接状态栏中文乱码**：后端 Perl 模块的中文字面量缺少 `use utf8`，被 PVE 的 JSON 编码按 Latin-1 字节二次编码成 `æµ‹è¯•...`。已给所有含中文的 Perl 模块和测试文件加上 `use utf8`，`pve-nas` CLI 输出加 UTF-8 层；测试连接与挂载警告中的中文现在正常显示。
13. **存储内容名称/顺序与 PVE 官方对齐**：原为「备份 / ISO / 容器模板 / 磁盘映像 / 容器根目录 / 片段 / 导入」，现改为与 PVE 9.3 官方目录存储一致的「磁盘映像 / ISO 镜像 / 容器模板 / 备份 / 容器 / 配置片段 / 导入」。
14. **PVE 存储支持指定子目录**：在「PVE 存储」区「存储内容」上方新增「存储目录」：默认勾选「跟随挂载目录（默认）」（使用挂载目录本身），取消勾选后可填挂载目录下的子目录（例如 `/mnt/nas/pve` 给备份/镜像用）。后端新增 `storage_path` 字段，必须是挂载目录本身或其子目录；存储仍以挂载目录作为 `is_mountpoint` 门禁（PVE 的 dir 插件支持路径字符串），NAS 未挂载时该存储保持 `inactive`，不会误写本地磁盘。`list`/API/CLI 均返回 `storage_path`，旧配置不受影响。
15. **NAS 重启后旧挂载失效（ESTALE）导致 LXC 启动失败**：NAS 重启后，已挂载的 NFS 仍留在 `/proc/mounts` 里，但访问返回 `Stale file handle`（errno 116）；PVE 的 `lxc-pve-prestart-hook` 检查绑定挂载源目录时 `-d /mnt/nvr` 失败并 `die`，Perl 以 errno 116 退出，界面表现为 `Script exited with status 116 / Failed to run lxc.hook.pre-start`，绑定该目录的容器（如 CT 106 Docker）无法启动。现在 `pve-nas-reconcile` 每轮对已挂载目标做 `stat` 健康检查（8 秒超时），发现失效/不可访问时自动 `umount`（失败则 `umount -l`）再按 fstab 重新挂载并记录日志；手动「挂载」和保存也会走同样的修复逻辑。NAS 仍离线时重新挂载失败会按重试退避记录并在恢复后自动挂上，不会让旧失效挂载一直残留。

另外两个环境相关的注意点（非插件问题）：

- NAS 的 `showmount -e` 列出的 `/export`、`/export/nas-nfs`、`/export/nvr` 只在 **NFSv3** 可挂；**NFSv4.2** 能挂的是 `/nas-nfs`、`/nvr`（即旧 fstab 里用的名字）。插件现在会自动探测并写回可用的版本和路径（见第 11 条），界面上的"探测"列表只是服务器声明，保存前建议点"测试"。
- 修改后端 Perl 模块后需 `systemctl restart pvedaemon pveproxy` 才生效（新建的 pveproxy worker 会重新加载模块）。
