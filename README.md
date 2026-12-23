# pve-nas-mount

Proxmox VE 的 NFS / SMB 挂载图形化管理插件。把"改 `/etc/fstab` + `mount` + `pct set -mpN`"这套命令行操作搬进 PVE 网页界面，并且**升级 PVE 不会被覆盖**。

> 状态：**M1（后端 + CLI + API）与 M2（LXC 挂载点 API）代码已完成，通过 129 项本地单元测试**，尚未在实际 PVE 主机上部署验证；M3（前端 JS + 注入）、M4（打包 / 一键安装）待做。

## 功能

- 任意修改 NFS 的服务器 / 导出路径，SMB 的服务器 / 共享名，挂载目录，挂载参数
- SMB 直接填用户名密码，保存前可点"测试认证"验证
- 添加时自动探测服务器上的导出路径（`showmount -e`）或共享（`smbclient -L`）
- 挂载规则可选：快速失败（`soft,timeo=15,retrans=2`）/ 稳定（`hard`）/ 自动按需（`x-systemd.automount`），`_netdev`、`nofail` 独立开关
- **自动重试**：挂载失败的条目由 systemd timer 按配置的间隔、次数重试（指数退避），可在界面上调整
- 删除 / 卸载保护：被容器 `mpN` 引用的挂载目录不允许卸载或删除，并列出是哪个容器
- **LXC 绑定挂载点**：`mpN` 增删改，可下拉选已管理的 NAS 挂载或手填主机路径；自动占用最小空编号；正在运行的容器改完提示需重启
- 自动为绑定了 NAS 路径的容器生成 `pve-container@<vmid>.service.d/nas-mounts.conf`（`RequiresMountsFor=`），保证容器在 NFS/SMB 挂载之后才启动；没有引用时自动清理
- `/etc/fstab` 只修改插件自己的托管块（`# >>> pve-nas-plugin: <id> >>> ... # <<< pve-nas-plugin`），你手写的条目一个字节都不动
- 每次修改 fstab 前备份到 `/var/backups/pve-nas/`，并先通过 `findmnt --verify` 校验，失败自动回滚

## 升级安全性

| 文件 | pve-manager 升级时 | 处理方式 |
|---|---|---|
| `/usr/share/pve-manager/index.html.tpl` | 被覆盖 | dpkg trigger + systemd path unit 自动重插一行 `<script>`（M3） |
| `/usr/share/perl5/PVE/API2.pm` | 被覆盖 | **完全不修改**。API 注册写在 perl sitelib 的 `PVE/API2.pm` 引导文件里，它先加载原版再追加注册 |
| `/usr/share/perl5/PVE/NasMount.pm` 等新文件 | 不受影响 | 不属于任何 PVE 包 |
| `/etc/pve/priv/nas-mounts.json`、`/etc/fstab` 托管块、`/etc/nas-credentials/`、`/etc/systemd/system/pve-container@*.d/` | 不受影响 | 插件自己的数据 |

## 架构

```
浏览器 ExtJS (M3)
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
   └─ mount / umount / showmount / smbclient / pct
```

### 仓库结构

```
backend/PVE/NasMount.pm              核心库
backend/PVE/API2/NasMount.pm         REST API
backend/PVE/NasMount/LXC.pm          LXC 挂载点（mpN）与容器启动依赖
backend/bootstrap/PVE/API2.pm        安装到 perl sitelib 的引导文件（不改原版 API2.pm）
sbin/pve-nas                         命令行工具
patch/pve-nas-patch                  幂等安装 / 重打补丁脚本
systemd/pve-nas-reconcile.{service,timer}   自动重试
frontend/pve-nas.js                  前端（M3）
t/unit-test.pl                       离线单元测试（83 项，无需 PVE 主机）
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

新建 NFS 示例：

```bash
curl -sk -b "PVEAuthCookie=$TICKET" -H "CSRFPreventionToken: $CSRF" \
  -X POST "https://127.0.0.1:8006/api2/json/nas/pve/mounts" \
  -d id=nas -d type=nfs -d server=11.11.11.9 -d export=/export/nas-nfs -d target=/mnt/nas
```

字段：`id`（`[a-z][a-z0-9_-]{0,20}`）、`type`（`nfs`/`cifs`）、`server`、`export`（NFS）、`share`（SMB）、`target`、`options`、`enabled`、`netdev`、`nofail`、`automount`、`username`/`password`/`domain`、`retry_enabled`、`retry_interval`（5–3600 秒）、`retry_max`（0 = 无限）、`comment`。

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

用 `t/lib/PVE/Tools.pm` 把文件系统和外部命令换成内存假实现，覆盖校验、fstab 渲染/冲突检测、创建/改导出路径/卸载/删除、SMB 凭据、重试退避与放弃、容器引用保护，以及 LXC 挂载点的增删改、自动编号、重复绑定拒绝、`RequiresMountsFor` drop-in 生成与清理等 129 项断言。无需 PVE 主机。

## 许可证

AGPL-3.0-or-later，见 [LICENSE](LICENSE)。

## 实测记录（PVE 9.2.2 测试节点）

M1 + M2 已在测试机（PVE 9.2.2，perl 5.40.1，单节点 `pve`）用真实 NFS / SMB / LXC 验证：

- `pve-nas-patch --no-restart`：安装、API 注册自检、`pvesh get /nas/pve/mounts` 自检全部通过
- `pvesh` 与真实 HTTPS（pveproxy + CSRF）两条路径都验证了：`GET/POST/PUT/DELETE /mounts`、`mount`、`unmount`、`discover`（NFS 与 SMB）、`test`、`reconcile`
- NFS：创建 → 写入 `/etc/fstab` 托管块 → 挂载 nfs4 → 列表显示挂载状态与容量 → 改导出路径 → 卸载 → 删除，全程通过
- SMB：`smbclient -L` 探测到共享列表；`username=guest` 空密码与匿名（`guest` 选项）两种挂载都被 NAS 以 `mount error(13)` 拒绝（NAS 需要真实凭据，属预期），失败信息原样回显且不会卡在密码提示
- LXC（CT 100）：`GET/POST/DELETE /lxc/100/mountpoints` 正确写入/删除 `/etc/pve/lxc/100.conf` 的 `mp0`，`RequiresMountsFor` drop-in 自动生成与清理，`pve-nas delete` 在容器引用时正确拒绝
- `pve-nas-reconcile.timer` 每 15 秒执行，日志正常

实测中修掉的三个坑（已在代码里）：

1. **`protected => 1`**：pveproxy 的 worker 以 `www-data` 运行，写 `/etc/fstab`、`/var/backups` 等 root 文件会 `Permission denied`。PVE 的机制是给需要 root 的 API 方法加 `protected => 1`，pveproxy 会自动把请求转发给本地 root 的 pvedaemon 执行。所有插件接口都已加上。
2. **`perl -T` 污点模式**：pvedaemon/pveproxy 带 `-T`，从配置文件读出的字符串是"污点"数据，传给 `exec` 会报 `Insecure dependency in exec`。`load_config`/`load_state` 统一做去污点处理，`run_cmd` 的参数也再兜一层。
3. **`PVE::Tools::run_command` 的 outfunc 逐行回调、不带换行符**：`showmount -e` 曾因此解析出空列表；`run_cmd` 现在每行补 `\n`，并改用 `eval` 而不是 `noerr` 以便拿到真实错误文本（`exit code 1`、`got signal`、超时等）。

另外两个环境相关的注意点（非插件问题）：

- NAS 的 `showmount -e` 列出的 `/export`、`/export/nas-nfs`、`/export/nvr` 只在 **NFSv3** 可挂；**NFSv4.2** 能挂的是 `/nas-nfs`、`/nvr`（即旧 fstab 里用的名字）。显式 `vers=4.2` 挂 `/export/nas-nfs` 会被服务端回 `No such file or directory`。界面上的"探测"列表只是服务器声明，保存前建议点"测试"。
- 修改后端 Perl 模块后需 `systemctl restart pvedaemon pveproxy` 才生效（新建的 pveproxy worker 会重新加载模块）。
