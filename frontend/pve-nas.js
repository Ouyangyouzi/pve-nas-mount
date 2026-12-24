/*
 * pve-nas-mount - Proxmox VE frontend
 *
 * Adds:
 *   - "NAS Mounts" tab to the node view (list / add / edit / mount / unmount / delete
 *     of NFS and SMB mounts managed by the plugin)
 *   - "Mount point (NAS / bind)" entries to the container Resources "Add" menu and
 *     an edit action for existing bind mount points
 *
 * This file is part of pve-nas-mount, licensed under AGPL-3.0-or-later.
 */
(function () {

    if (window.__PVENAS_LOADED__) {
        return;
    }
    window.__PVENAS_LOADED__ = true;

    // ---------------------------------------------------------------------
    // Tiny translation helper: PVE's gettext catalog has no strings for this
    // plugin, so use a built-in Chinese dictionary when the PVE UI itself is
    // running in Chinese.
    // ---------------------------------------------------------------------

    const ZH = {
        'NAS Mounts': 'NAS 挂载',
        'Add NFS': '新增 NFS 挂载',
        'Add SMB': '新增 SMB 挂载',
        'Add NFS mount': '新增 NFS 挂载',
        'Add SMB mount': '新增 SMB 挂载',
        'Edit mount {0}': '编辑挂载 {0}',
        'Discover': '扫描共享',
        'Test connection': '测试连接',
        'Connection test': '连接测试',
        'failed': '失败',
        '{0} entries found': '扫描到 {0} 个共享',
        'Save': '保存',
        'Cancel': '取消',
        'Reload': '刷新',
        'Mount': '挂载',
        'Unmount': '卸载',
        'Edit': '编辑',
        'Remove': '删除',
        'Confirm': '确认',
        'Error': '错误',
        'Warning': '警告',
        'Info': '信息',
        'ID': 'ID',
        'Type': '类型',
        'Server': '服务器',
        'Export / Share': '导出 / 共享',
        'Export path': '导出路径 (NFS)',
        'SMB share': '共享文件夹 (SMB)',
        'Username': '用户名',
        'Password': '密码',
        'Domain': '域（可选）',
        'Mount directory': '主机挂载目录',
        'Mount options': '挂载参数',
        'Enabled': '启用',
        'wait for network': '等待网络就绪',
        'do not block boot when unavailable': '不可用时不要阻塞开机',
        'Automount': '自动挂载',
        'x-systemd.automount (mount on first access)': 'x-systemd.automount（首次访问时自动挂载）',
        'Auto retry': '自动重试',
        'Retry interval (s)': '重试间隔（秒）',
        'Max retries (0=unlimited)': '最大重试次数（0=无限）',
        'Comment': '备注',
        'Status': '状态',
        'State': '状态',
        'Usage': '使用量',
        'Mounted': '已挂载',
        'Not mounted': '未挂载',
        'Disabled': '已禁用',
        'Unmounted (paused)': '已卸载（暂停重试）',
        'Failed (gave up)': '失败（已放弃重试）',
        'Failed, retrying': '失败，重试中',
        'Source mismatch': '来源不一致',
        'leave empty to keep stored password': '留空则保留已保存的密码',
        'lower case letter, digits, _ and -, max 21 chars': '小写字母开头，可含数字、_ 和 -，最多 21 个字符',
        'Select an entry first': '请先选择一条记录',
        'Select a mount point entry first': '请先选择一个挂载点条目',
        'Unmount {0} ({1})?': '卸载 {0}（{1}）？',
        'Remove mount definition {0}?': '删除挂载配置 {0}？',
        'Host path': '主机路径（已配置的 NAS 挂载）',
        'Path in container': '容器内路径',
        'Mount point': '挂载点编号 (mpN)',
        'default: same as host path': '默认：与主机路径相同',
        'leave empty for automatic (mpN)': '留空自动分配 (mpN)',
        'Read-only': '只读',
        'Backup': '参与备份',
        'Add mount point to container {0}': '为容器 {0} 添加 NAS 挂载点',
        'Edit mount point {0} of container {1}': '编辑容器 {1} 的挂载点 {0}',
        'Mount point (NAS / bind)': '挂载 NAS 到容器（NFS / SMB）',
        'Edit mount point (NAS / bind)': '编辑挂载点（NAS / 绑定路径）',
        'The container must be restarted for the mount point change to take effect. Restart now?': '挂载点修改需要重启容器后生效，现在重启吗？',
        'Restart required': '需要重启',
        'Only bind mount points (host paths) can be edited here': '这里只能编辑绑定挂载点（主机路径）',
        'Create NFS mount...': '新建 NFS 挂载…',
        'Create SMB mount...': '新建 SMB 挂载…',
        'Select or create a NAS mount': '选择或新建 NAS 挂载',
        'No NAS mounts yet - create one below': '尚未配置 NAS 挂载，请点下方按钮新建',
        'New mount saved, please select the container path if needed': '新挂载已保存，请确认容器内路径',
        'PVE storage': 'PVE 存储',
        'register mount directory as Directory storage': '把挂载目录注册为 PVE「目录」存储（数据中心 → 存储可用）',
        'Storage ID': '存储 ID',
        'Shared': '共享',
        'available on all nodes': '所有节点可用（共享存储）',
        'Content': '存储内容',
        'Backups': '备份',
        'ISOs': 'ISO 镜像',
        'Templates': '容器模板',
        'Disk images': '磁盘映像',
        'Container rootdir': '容器',
        'Snippets': '配置片段',
        'Import': '导入',
        'NAS mount: NFS (pve-nas-mount)': 'NAS 挂载：NFS（注册为 PVE 存储）',
        'NAS mount: SMB (pve-nas-mount)': 'NAS 挂载：SMB（注册为 PVE 存储）',
        'Mount an NFS/SMB share with the pve-nas-mount plugin and register it as a PVE Directory storage':
            '用 pve-nas-mount 插件挂载 NFS / SMB，并自动注册为 PVE 目录存储',
        'Datastore.Allocate permission required': '需要 Datastore.Allocate 权限',
        'Mount NAS to VM (NFS / SMB, Virtiofs)': '挂载 NAS 到虚拟机（NFS / SMB → Virtiofs）',
        'Share NAS mount with VM {0} (Virtiofs)': '把 NAS 挂载共享给虚拟机 {0}（Virtiofs）',
        'Virtiofs shared directory': 'Virtiofs 共享目录（NAS 挂载）',
        'Cache mode': '缓存策略',
        'Automatic (auto)': '自动 (auto)',
        'Always (always)': '总是 (always)',
        'Metadata only (metadata)': '仅元数据 (metadata)',
        'Never (never)': '不缓存 (never)',
        'Direct I/O': '直接 IO',
        'honor O_DIRECT from guest applications': '遵循虚拟机内的 O_DIRECT 标志',
        'Guest mount command': '虚拟机内挂载命令',
        'Select a mount first': '请先选择要共享的 NAS 挂载',
        'No NAS mounts available - create one below': '还没有可用的 NAS 挂载，请点下方按钮新建',
        'This mount is already shared with the VM as {0} (tag {1})':
            '该挂载已经共享给这台虚拟机（{0}，标签 {1}）',
        'Added as {0} (tag {1}). In the Linux VM run: mount -t virtiofs {1} /mnt/{2}':
            '已添加为 {0}（标签 {1}）。在 Linux 虚拟机内执行: mount -t virtiofs {1} /mnt/{2}',
        'Pending change: restart the VM to apply it. Restart now?':
            '更改处于待生效（pending）状态，需要重启虚拟机才能生效。现在重启虚拟机吗？',
        'Mount strategy': '挂载策略',
        'If NAS disconnects': '断线时',
        'Protocol': '协议',
        'Fail fast (recommended)': '快速报错（推荐）',
        'Keep retrying (may hang)': '持续重试（可能卡住）',
        'Recommended: reads/writes return an error quickly when the NAS is offline, so programs and shutdown are not stuck.':
            '推荐：NAS 断线时读写会快速报错，不会把程序和关机拖住。',
        'If the NAS is offline, reads/writes keep waiting and may block programs or shutdown; only use for databases or when required.':
            'NAS 断线时读写会一直等待重试，可能卡住程序或关机；只有数据库等必须强一致的场景才建议使用。',
        'Advanced: edit raw mount options manually': '高级：手动填写挂载参数',
        'NFS v4.2 (recommended)': 'NFS 4.2（推荐）',
        'NFS v4.1': 'NFS 4.1',
        'NFS v4.0': 'NFS 4.0',
        'NFS v3 (older NAS)': 'NFS 3（旧 NAS）',
        'SMB 3.1.1 (recommended)': 'SMB 3.1.1（推荐）',
        'SMB 3.0': 'SMB 3.0',
        'SMB 2.1 (older NAS)': 'SMB 2.1（旧 NAS）',
        'Auto (do not force a version)': '自动（不强制版本）',
        'Storage directory': '存储目录',
        'Follow mount directory (default)': '跟随挂载目录（默认）',
        'Please enter a storage directory or check "Follow mount directory"':
            '请填写存储目录，或勾选「跟随挂载目录」',
        'Storage directory must be inside mount directory {0}': '存储目录必须位于挂载目录 {0} 内',
        'Auto-detect NFS version and export path': '自动识别 NFS 版本与导出路径',
    };

    const IS_ZH =
        typeof gettext === 'function'
            ? gettext('Resources') !== 'Resources'
            : (window.navigator.language || '').toLowerCase().indexOf('zh') === 0;

    function L(s) {
        if (IS_ZH && Object.prototype.hasOwnProperty.call(ZH, s)) {
            return ZH[s];
        }
        return typeof gettext === 'function' ? gettext(s) : s;
    }

    // Proxmox.Utils.API2Request prefixes "/api2/extjs" itself (and expects the
    // {success, data} envelope), so API2Request URLs must not start with "/api2".
    const API_BASE = (node) => `/nas/${node}`;
    const API_JSON = (node) => `/api2/json/nas/${node}`;

    const NATIVE_OPTIONS = 'vers=4.2,rw,soft,timeo=15,retrans=2';
    const CIFS_OPTIONS = 'vers=3.1.1,iocharset=utf8,file_mode=0777,dir_mode=0777,soft';

    // Friendly mount presets.  The raw mount options string is still stored in
    // the backend config, but the dialog presents two simple choices instead:
    // what to do when the NAS is unreachable, and which protocol version to use.
    function mountOptionDefaults(type) {
        return type === 'cifs'
            ? { strategy: 'soft', version: '3.1.1' }
            : { strategy: 'soft', version: '4.2' };
    }

    function buildMountOptions(type, strategy, version) {
        let parts = [];
        if (version && version !== 'auto') {
            parts.push('vers=' + version);
        }
        if (type === 'cifs') {
            parts.push('iocharset=utf8', 'file_mode=0777', 'dir_mode=0777');
            parts.push(strategy === 'hard' ? 'hard' : 'soft');
        } else {
            parts.push('rw');
            if (strategy === 'hard') {
                parts.push('hard', 'timeo=600', 'retrans=2');
            } else {
                parts.push('soft', 'timeo=15', 'retrans=2');
            }
        }
        return parts.join(',');
    }

    function parseMountOptions(type, opts) {
        let dflt = mountOptionDefaults(type);
        if (!opts) {
            return { strategy: dflt.strategy, version: dflt.version, custom: false };
        }
        let tokens = String(opts)
            .split(',')
            .map(function (s) {
                return s.trim();
            })
            .filter(Boolean);
        let strategy = tokens.indexOf('hard') >= 0 ? 'hard' : 'soft';
        let version = 'auto';
        for (let t of tokens) {
            if (/^vers=/.test(t)) {
                version = t.slice(5);
            }
        }
        let supported =
            type === 'cifs'
                ? ['3.1.1', '3.0', '2.1', 'auto']
                : ['4.2', '4.1', '4.0', '3', 'auto'];
        if (supported.indexOf(version) < 0) {
            return { strategy: dflt.strategy, version: dflt.version, custom: true, raw: String(opts) };
        }
        let norm = function (s) {
            return String(s)
                .split(',')
                .map(function (x) {
                    return x.trim();
                })
                .filter(Boolean)
                .sort()
                .join(',');
        };
        if (norm(buildMountOptions(type, strategy, version)) === norm(opts)) {
            return { strategy: strategy, version: version, custom: false };
        }
        return { strategy: strategy, version: version, custom: true, raw: String(opts) };
    }

    function fmtSize(bytes) {
        if (bytes === undefined || bytes === null) {
            return '';
        }
        if (Proxmox.Utils && Ext.isFunction(Proxmox.Utils.format_size)) {
            return Proxmox.Utils.format_size(bytes);
        }
        let v = bytes;
        const units = ['B', 'KiB', 'MiB', 'GiB', 'TiB'];
        let i = 0;
        while (v >= 1024 && i < units.length - 1) {
            v /= 1024;
            i++;
        }
        return v.toFixed(1) + ' ' + units[i];
    }

    function stateInfo(rec) {
        if (rec.mounted) {
            if (rec.source_matches === 0) {
                return { text: L('Source mismatch'), color: '#e07a00' };
            }
            return { text: L('Mounted'), color: '#3da13d' };
        }
        if (!rec.enabled) {
            return { text: L('Disabled'), color: '#999' };
        }
        if (rec.paused) {
            return { text: L('Unmounted (paused)'), color: '#999' };
        }
        if (rec.gaveup) {
            return { text: L('Failed (gave up)'), color: '#c94a4a' };
        }
        if (rec.retry_attempts > 0) {
            return { text: L('Failed, retrying'), color: '#e07a00' };
        }
        return { text: L('Not mounted'), color: '#999' };
    }

    function reloadGrid(grid) {
        if (grid && grid.store) {
            grid.store.load();
        }
    }

    // ---------------------------------------------------------------------
    // Mount edit window (NFS / SMB)
    // ---------------------------------------------------------------------

    Ext.define('PVE.nas.MountEdit', {
        extend: 'Ext.window.Window',
        alias: 'widget.pveNasMountEdit',

        width: 560,
        modal: true,
        resizable: false,
        bodyPadding: 10,
        layout: 'anchor',
        defaults: { anchor: '100%', labelWidth: 130 },

        initComponent: function () {
            let me = this;

            me.isNew = !me.rec;
            me.mtype = me.rec ? me.rec.get('type') : me.targetType || 'nfs';
            me.nodename = me.nodename || Proxmox.NodeName;

            const isCifs = me.mtype === 'cifs';

            let exportCombo = Ext.create('Ext.form.field.ComboBox', {
                fieldLabel: L('Export path'),
                name: 'export',
                editable: true,
                forceSelection: false,
                allowBlank: false,
                emptyText: '/export/nas-nfs',
                displayField: 'export',
                valueField: 'export',
                queryMode: 'local',
                store: { fields: ['export'], data: [] },
                hidden: isCifs,
                disabled: isCifs,
            });

            let shareCombo = Ext.create('Ext.form.field.ComboBox', {
                fieldLabel: L('SMB share'),
                name: 'share',
                editable: true,
                forceSelection: false,
                allowBlank: !isCifs,
                displayField: 'share',
                valueField: 'share',
                queryMode: 'local',
                store: { fields: ['share'], data: [] },
                hidden: !isCifs,
                disabled: !isCifs,
            });

            let usernameField = Ext.create('Ext.form.field.Text', {
                fieldLabel: L('Username'),
                name: 'username',
                allowBlank: true,
                hidden: !isCifs,
                disabled: !isCifs,
            });

            let passwordField = Ext.create('Ext.form.field.Text', {
                fieldLabel: L('Password'),
                name: 'password',
                inputType: 'password',
                allowBlank: true,
                hidden: !isCifs,
                disabled: !isCifs,
                emptyText: me.isNew ? '' : L('leave empty to keep stored password'),
            });

            let domainField = Ext.create('Ext.form.field.Text', {
                fieldLabel: L('Domain'),
                name: 'domain',
                allowBlank: true,
                hidden: !isCifs,
                disabled: !isCifs,
            });

            const CONTENT_TYPES = [
                ['images', 'Disk images'],
                ['iso', 'ISOs'],
                ['vztmpl', 'Templates'],
                ['backup', 'Backups'],
                ['rootdir', 'Container rootdir'],
                ['snippets', 'Snippets'],
                ['import', 'Import'],
            ];
            const defaultContent = ['backup', 'iso', 'vztmpl', 'import'];
            const makeContentBox = (key, label) => ({
                xtype: 'checkboxfield',
                name: 'content_' + key,
                boxLabel: L(label),
                hideLabel: true,
                inputValue: 1,
                uncheckedValue: 0,
                width: 108,
                checked: defaultContent.indexOf(key) >= 0,
            });
            const storageOnInit =
                me.withStorage || !!(me.rec && me.rec.get('pve_storage'));

            const pveStorageBox = {
                xtype: 'checkboxfield',
                fieldLabel: L('PVE storage'),
                name: 'pve_storage',
                inputValue: 1,
                uncheckedValue: 0,
                checked: storageOnInit,
                boxLabel: L('register mount directory as Directory storage'),
            };
            const storageFields = [
                pveStorageBox,
                {
                    xtype: 'textfield',
                    fieldLabel: L('Storage ID'),
                    name: 'storage_id',
                    allowBlank: true,
                    emptyText: me.rec ? me.rec.get('id') : '',
                },
                {
                    xtype: 'checkboxfield',
                    fieldLabel: L('Shared'),
                    name: 'storage_shared',
                    inputValue: 1,
                    uncheckedValue: 0,
                    boxLabel: L('available on all nodes'),
                },
                {
                    xtype: 'fieldcontainer',
                    fieldLabel: L('Storage directory'),
                    layout: 'hbox',
                    items: [
                        {
                            xtype: 'checkboxfield',
                            name: 'storage_path_follow',
                            inputValue: 1,
                            uncheckedValue: 0,
                            checked: true,
                            width: 158,
                            boxLabel: L('Follow mount directory (default)'),
                        },
                        {
                            xtype: 'textfield',
                            name: 'storage_path',
                            flex: 1,
                            margin: '0 0 0 4',
                            allowBlank: true,
                            emptyText: '/mnt/nas/pve',
                            disabled: true,
                        },
                    ],
                },
                {
                    xtype: 'fieldcontainer',
                    fieldLabel: L('Content'),
                    layout: 'hbox',
                    items: CONTENT_TYPES.slice(0, 4).map((c) => makeContentBox(c[0], c[1])),
                },
                {
                    xtype: 'fieldcontainer',
                    fieldLabel: '',
                    labelSeparator: '',
                    layout: 'hbox',
                    items: CONTENT_TYPES.slice(4).map((c) => makeContentBox(c[0], c[1])),
                },
            ];

            const optDefaults = mountOptionDefaults(me.mtype);
            const initialOpts = parseMountOptions(
                me.mtype,
                me.rec ? me.rec.get('options') || '' : '',
            );

            const versionChoices = isCifs
                ? [
                      ['3.1.1', 'SMB 3.1.1 (recommended)'],
                      ['3.0', 'SMB 3.0'],
                      ['2.1', 'SMB 2.1 (older NAS)'],
                      ['auto', 'Auto (do not force a version)'],
                  ]
                : [
                      ['4.2', 'NFS v4.2 (recommended)'],
                      ['4.1', 'NFS v4.1'],
                      ['4.0', 'NFS v4.0'],
                      ['3', 'NFS v3 (older NAS)'],
                      ['auto', 'Auto (do not force a version)'],
                  ];

            let strategyCombo = Ext.create('Ext.form.field.ComboBox', {
                fieldLabel: L('If NAS disconnects'),
                labelWidth: 58,
                labelAlign: 'right',
                name: 'connect_strategy',
                editable: false,
                forceSelection: true,
                allowBlank: false,
                queryMode: 'local',
                displayField: 'text',
                valueField: 'value',
                store: {
                    fields: ['value', 'text'],
                    data: [
                        { value: 'soft', text: L('Fail fast (recommended)') },
                        { value: 'hard', text: L('Keep retrying (may hang)') },
                    ],
                },
                value: initialOpts.strategy || optDefaults.strategy,
                flex: 1,
            });

            let versionCombo = Ext.create('Ext.form.field.ComboBox', {
                fieldLabel: L('Protocol'),
                labelWidth: 38,
                labelAlign: 'right',
                margin: '0 0 0 6',
                width: 172,
                name: 'protocol_version',
                editable: false,
                forceSelection: true,
                allowBlank: false,
                queryMode: 'local',
                displayField: 'text',
                valueField: 'value',
                store: {
                    fields: ['value', 'text'],
                    data: versionChoices.map(function (c) {
                        return { value: c[0], text: L(c[1]) };
                    }),
                },
                value: initialOpts.version || optDefaults.version,
            });

            let strategyHint = Ext.create('Ext.form.field.Display', {
                hideLabel: true,
                width: '100%',
                value: '',
                style: 'color:#888; white-space:normal; line-height:16px;',
            });

            let customOptionsBox = Ext.create('Ext.form.field.Checkbox', {
                hideLabel: true,
                name: 'custom_options',
                inputValue: 1,
                uncheckedValue: 0,
                boxLabel: L('Advanced: edit raw mount options manually'),
                checked: !!initialOpts.custom,
            });

            let optionsField = Ext.create('Ext.form.field.Text', {
                fieldLabel: L('Mount options'),
                name: 'options',
                allowBlank: true,
                emptyText: isCifs ? CIFS_OPTIONS : NATIVE_OPTIONS,
                value: initialOpts.custom ? initialOpts.raw || '' : '',
                hidden: !initialOpts.custom,
                disabled: !initialOpts.custom,
            });

            const isCustomOptions = function () {
                return !!customOptionsBox.getValue();
            };
            const currentOptions = function () {
                return buildMountOptions(
                    me.mtype,
                    strategyCombo.getValue() || optDefaults.strategy,
                    versionCombo.getValue() || optDefaults.version,
                );
            };
            const syncOptionFields = function (prefill) {
                let custom = isCustomOptions();
                let strategy = strategyCombo.getValue() === 'hard' ? 'hard' : 'soft';
                strategyHint.setValue(
                    strategy === 'hard'
                        ? L('If the NAS is offline, reads/writes keep waiting and may block programs or shutdown; only use for databases or when required.')
                        : L('Recommended: reads/writes return an error quickly when the NAS is offline, so programs and shutdown are not stuck.'),
                );
                strategyHint.setHidden(custom);
                strategyCombo.setDisabled(custom);
                versionCombo.setDisabled(custom);
                if (custom) {
                    if (prefill && !optionsField.getValue()) {
                        optionsField.setValue(currentOptions());
                    }
                    optionsField.setHidden(false);
                    optionsField.setDisabled(false);
                } else {
                    optionsField.setHidden(true);
                    optionsField.setDisabled(true);
                    if (prefill === 'clear') {
                        optionsField.setValue('');
                    }
                }
            };
            strategyCombo.on('change', function () {
                if (!isCustomOptions()) {
                    syncOptionFields();
                }
            });
            customOptionsBox.on('change', function () {
                syncOptionFields(true);
            });

            let form = Ext.create('Ext.form.Panel', {
                border: 0,
                bodyStyle: 'background: transparent',
                layout: 'anchor',
                defaults: { anchor: '100%', labelWidth: 130 },
                items: [
                    {
                        xtype: 'textfield',
                        fieldLabel: L('ID'),
                        name: 'id',
                        allowBlank: false,
                        regex: /^[a-z][a-z0-9_-]{0,20}$/,
                        regexText: L('lower case letter, digits, _ and -, max 21 chars'),
                        disabled: !me.isNew,
                        value: me.rec ? me.rec.get('id') : '',
                    },
                    {
                        xtype: 'textfield',
                        fieldLabel: L('Server'),
                        name: 'server',
                        allowBlank: false,
                        emptyText: '11.11.11.9',
                    },
                    exportCombo,
                    shareCombo,
                    usernameField,
                    passwordField,
                    domainField,
                    {
                        xtype: 'textfield',
                        fieldLabel: L('Mount directory'),
                        name: 'target',
                        allowBlank: false,
                        emptyText: '/mnt/nas',
                    },
                    {
                        xtype: 'fieldcontainer',
                        fieldLabel: L('Mount strategy'),
                        layout: 'vbox',
                        items: [
                            {
                                xtype: 'fieldcontainer',
                                layout: 'hbox',
                                width: '100%',
                                items: [strategyCombo, versionCombo],
                            },
                            strategyHint,
                            customOptionsBox,
                        ],
                    },
                    optionsField,
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: L('Enabled'),
                        name: 'enabled',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: true,
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: L('_netdev'),
                        name: 'netdev',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: true,
                        boxLabel: L('wait for network'),
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: L('nofail'),
                        name: 'nofail',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: true,
                        boxLabel: L('do not block boot when unavailable'),
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: L('Automount'),
                        name: 'automount',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: false,
                        boxLabel: L('x-systemd.automount (mount on first access)'),
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: L('Auto retry'),
                        name: 'retry_enabled',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: true,
                    },
                    {
                        xtype: 'numberfield',
                        fieldLabel: L('Retry interval (s)'),
                        name: 'retry_interval',
                        minValue: 5,
                        maxValue: 3600,
                        value: 30,
                    },
                    {
                        xtype: 'numberfield',
                        fieldLabel: L('Max retries (0=unlimited)'),
                        name: 'retry_max',
                        minValue: 0,
                        maxValue: 1000,
                        value: 0,
                    },
                    {
                        xtype: 'textfield',
                        fieldLabel: L('Comment'),
                        name: 'comment',
                        allowBlank: true,
                    },
                    ...storageFields,
                ],
            });

            const syncStorageFields = function () {
                let fform = form.getForm();
                let on = !!fform.findField('pve_storage').getValue();
                fform.getFields().each(function (f) {
                    if (f.name && /^(storage_|content_)/.test(f.name)) {
                        if (on) {
                            f.enable();
                        } else {
                            f.disable();
                        }
                    }
                });
                let pathField = fform.findField('storage_path');
                if (!on) {
                    pathField.disable();
                    return;
                }
                let follow = !!fform.findField('storage_path_follow').getValue();
                let target = fform.findField('target').getValue() || '';
                if (follow) {
                    pathField.setValue(target);
                    pathField.disable();
                } else {
                    if (!pathField.getValue()) {
                        pathField.setValue(target);
                    }
                    pathField.enable();
                }
            };
            form.getForm().findField('pve_storage').on('change', syncStorageFields);
            form.getForm().findField('storage_path_follow').on('change', syncStorageFields);
            form.getForm().findField('target').on('change', function () {
                if (form.getForm().findField('storage_path_follow').getValue()) {
                    syncStorageFields();
                }
            });
            syncStorageFields();

            let statusBox = Ext.create('Ext.form.field.Display', {
                fieldLabel: L('Status'),
                value: '',
                hidden: true,
            });
            form.add(statusBox);

            let showResult = function (res, isError) {
                let msg = res.message || (isError ? res.htmlStatus : '') || '';
                statusBox.setValue(msg);
                statusBox.setHidden(!msg);
                if (isError || res.ok === 0 || (res.ok === false)) {
                    Ext.Msg.alert(L('Connection test'), msg || L('failed'));
                }
            };

            let discoverBtn = Ext.create('Ext.button.Button', {
                text: L('Discover'),
                iconCls: 'fa fa-search',
                handler: function () {
                    let params = {
                        type: me.mtype,
                        server: form.down('field[name=server]').getValue(),
                    };
                    if (isCifs) {
                        params.username = form.down('field[name=username]').getValue();
                        params.password = form.down('field[name=password]').getValue();
                        params.domain = form.down('field[name=domain]').getValue();
                    }
                    Proxmox.Utils.API2Request({
                        url: API_BASE(me.nodename) + '/discover',
                        method: 'POST',
                        params: params,
                        waitMsgTarget: me,
                        failure: function (response) {
                            showResult({ htmlStatus: response.htmlStatus }, true);
                        },
                        success: function (response) {
                            let data = response.result.data;
                            if (!data.ok) {
                                showResult(data);
                                return;
                            }
                            let combo = isCifs ? shareCombo : exportCombo;
                            let key = isCifs ? 'share' : 'export';
                            combo.getStore().loadData(data.items || []);
                            combo.expand();
                            showResult({
                                ok: 1,
                                message: Ext.String.format(
                                    L('{0} entries found'),
                                    (data.items || []).length,
                                ),
                            });
                        },
                    });
                },
            });

            let testBtn = Ext.create('Ext.button.Button', {
                text: L('Test connection'),
                iconCls: 'fa fa-plug',
                handler: function () {
                    let v = form.getValues();
                    let params = {
                        type: me.mtype,
                        server: v.server,
                        export: v.export,
                        share: v.share,
                        username: v.username,
                        password: v.password,
                        domain: v.domain,
                    };
                    if (!isCifs) {
                        params.options = isCustomOptions() ? v.options || '' : currentOptions();
                    }
                    if (!me.isNew) {
                        params.id = me.rec.get('id');
                    }
                    Proxmox.Utils.API2Request({
                        url: API_BASE(me.nodename) + '/test',
                        method: 'POST',
                        params: params,
                        waitMsgTarget: me,
                        failure: function (response) {
                            showResult({ htmlStatus: response.htmlStatus }, true);
                        },
                        success: function (response) {
                            let data = response.result.data || {};
                            if (!isCifs && data.detected) {
                                let det = data.detected;
                                if (det.export) {
                                    exportCombo.setValue(det.export);
                                    exportCombo.getStore().loadData([{ export: det.export }]);
                                }
                                let parsed = parseMountOptions(me.mtype, det.options || '');
                                if (parsed.custom) {
                                    customOptionsBox.setValue(1);
                                    optionsField.setValue(det.options || '');
                                } else {
                                    customOptionsBox.setValue(0);
                                    strategyCombo.setValue(parsed.strategy || optDefaults.strategy);
                                    versionCombo.setValue(parsed.version || optDefaults.version);
                                    optionsField.setValue('');
                                }
                                syncOptionFields();
                            }
                            showResult(data);
                        },
                    });
                },
            });

            Ext.apply(me, {
                title: me.isNew
                    ? me.mtype === 'cifs'
                        ? L('Add SMB mount')
                        : L('Add NFS mount')
                    : Ext.String.format(L('Edit mount {0}'), me.rec.get('id')),
                items: [form],
                buttons: [
                    discoverBtn,
                    testBtn,
                    '->',
                    {
                        text: L('Save'),
                        iconCls: 'fa fa-floppy-o',
                        handler: function () {
                            let v = form.getValues();
                            let fform = form.getForm();
                            let params = {
                                type: me.mtype,
                                server: v.server,
                                target: v.target,
                                options: isCustomOptions() ? v.options || '' : currentOptions(),
                                enabled: v.enabled ? 1 : 0,
                                netdev: v.netdev ? 1 : 0,
                                nofail: v.nofail ? 1 : 0,
                                automount: v.automount ? 1 : 0,
                                retry_enabled: v.retry_enabled ? 1 : 0,
                                retry_interval: v.retry_interval,
                                retry_max: v.retry_max,
                                comment: v.comment || '',
                                pve_storage: fform.findField('pve_storage').getValue() ? 1 : 0,
                            };
                            if (params.pve_storage) {
                                let contents = ['backup', 'iso', 'vztmpl', 'images', 'rootdir', 'snippets', 'import'].filter(
                                    function (c) {
                                        return fform.findField('content_' + c).getValue();
                                    },
                                );
                                params.storage_id =
                                    fform.findField('storage_id').getValue() ||
                                    v.id ||
                                    (me.rec ? me.rec.get('id') : '');
                                params.storage_content = contents.join(',');
                                params.storage_shared = fform.findField('storage_shared').getValue()
                                    ? 1
                                    : 0;
                                let follow = !!fform.findField('storage_path_follow').getValue();
                                let spath = String(fform.findField('storage_path').getValue() || '')
                                    .trim()
                                    .replace(/\/+$/, '');
                                if (follow) {
                                    params.storage_path = '';
                                } else {
                                    if (!spath) {
                                        Ext.Msg.alert(
                                            L('Error'),
                                            L('Please enter a storage directory or check "Follow mount directory"'),
                                        );
                                        return;
                                    }
                                    let target = String(v.target || '')
                                        .trim()
                                        .replace(/\/+$/, '');
                                    if (
                                        spath !== target &&
                                        spath.indexOf(target + '/') !== 0
                                    ) {
                                        Ext.Msg.alert(
                                            L('Error'),
                                            Ext.String.format(
                                                L('Storage directory must be inside mount directory {0}'),
                                                target,
                                            ),
                                        );
                                        return;
                                    }
                                    params.storage_path = spath;
                                }
                            }
                            if (isCifs) {
                                params.share = v.share;
                                params.username = v.username || '';
                                params.domain = v.domain || '';
                                if (v.password) {
                                    params.password = v.password;
                                }
                            } else {
                                params.export = v.export;
                            }
                            let url;
                            let method;
                            if (me.isNew) {
                                params.id = v.id;
                                url = API_BASE(me.nodename) + '/mounts';
                                method = 'POST';
                            } else {
                                url = API_BASE(me.nodename) + '/mounts/' + me.rec.get('id');
                                method = 'PUT';
                            }
                            Proxmox.Utils.API2Request({
                                url: url,
                                method: method,
                                params: params,
                                waitMsgTarget: me,
                                failure: function (response) {
                                    Ext.Msg.alert(L('Error'), response.htmlStatus);
                                },
                                success: function (response) {
                                    let data = response.result.data || {};
                                    if (data.warning) {
                                        Ext.Msg.alert(L('Warning'), data.warning);
                                    }
                                    if (data.detected) {
                                        if (data.detected.export) {
                                            params.export = data.detected.export;
                                        }
                                        if (data.detected.options) {
                                            params.options = data.detected.options;
                                        }
                                    }
                                    if (Ext.isFunction(me.onSaved)) {
                                        me.onSaved(params);
                                    }
                                    me.afterSave();
                                    me.close();
                                },
                            });
                        },
                    },
                    {
                        text: L('Cancel'),
                        handler: function () {
                            me.close();
                        },
                    },
                ],
                listeners: {
                    destroy: function () {
                        if (Ext.isFunction(me.onDone)) {
                            me.onDone();
                        }
                    },
                },
            });

            me.callParent();

            if (!me.isNew) {
                let d = me.rec.data;
                form.getForm().setValues({
                    id: d.id,
                    server: d.server || '',
                    export: d.export || '',
                    share: d.share || '',
                    username: d.username || '',
                    domain: d.domain || '',
                    target: d.target || '',
                    enabled: d.enabled ? 1 : 0,
                    netdev: d.netdev ? 1 : 0,
                    nofail: d.nofail ? 1 : 0,
                    automount: d.automount ? 1 : 0,
                    retry_enabled: d.retry && d.retry.enabled ? 1 : 0,
                    retry_interval: d.retry ? d.retry.interval : 30,
                    retry_max: d.retry ? d.retry.max : 0,
                    comment: d.comment || '',
                    pve_storage: d.pve_storage ? 1 : 0,
                    storage_id: d.storage_id || '',
                    storage_shared: d.storage_shared ? 1 : 0,
                });
                let contents = String(d.storage_content || defaultContent.join(',')).split(',');
                ['backup', 'iso', 'vztmpl', 'images', 'rootdir', 'snippets', 'import'].forEach(
                    function (c) {
                        form.getForm()
                            .findField('content_' + c)
                            .setValue(contents.indexOf(c) >= 0 ? 1 : 0);
                    },
                );
                if (d.export) {
                    exportCombo.getStore().loadData([{ export: d.export }]);
                }
                if (d.share) {
                    shareCombo.getStore().loadData([{ share: d.share }]);
                }
                let customPath = d.storage_path || '';
                form.getForm().findField('storage_path_follow').setValue(customPath ? 0 : 1);
                form.getForm().findField('storage_path').setValue(customPath || d.target || '');
                let parsed = parseMountOptions(me.mtype, d.options || '');
                strategyCombo.setValue(parsed.strategy || optDefaults.strategy);
                versionCombo.setValue(parsed.version || optDefaults.version);
                customOptionsBox.setValue(parsed.custom ? 1 : 0);
                optionsField.setValue(parsed.custom ? parsed.raw || '' : '');
            }
            syncOptionFields();
            syncStorageFields();

            me.form = form;
        },

        afterSave: function () {
            // overwritten by caller through onDone
        },
    });

    // ---------------------------------------------------------------------
    // Node view: "NAS Mounts" panel
    // ---------------------------------------------------------------------

    Ext.define('PVE.nas.MountsPanel', {
        extend: 'Ext.panel.Panel',
        alias: 'widget.pveNasMountsPanel',

        border: 0,
        layout: 'fit',
        nodename: undefined,

        initComponent: function () {
            let me = this;
            me.nodename = me.nodename || Proxmox.NodeName;

            const store = Ext.create('Ext.data.Store', {
                fields: [
                    'id',
                    'type',
                    'server',
                    'export',
                    'share',
                    'target',
                    'enabled',
                    'netdev',
                    'nofail',
                    'automount',
                    'options',
                    'retry',
                    'comment',
                    'mounted',
                    'source',
                    'source_expected',
                    'source_matches',
                    'fstype',
                    'size',
                    'used',
                    'avail',
                    'paused',
                    'gaveup',
                    'retry_attempts',
                    'last_error',
                    'username',
                    'has_password',
                    'pve_storage',
                    'storage_id',
                    'storage_content',
                    'storage_path',
                    'storage_shared',
                ],
                proxy: {
                    type: 'ajax',
                    url: API_JSON(me.nodename) + '/mounts',
                    reader: { type: 'json', rootProperty: 'data' },
                },
                pageSize: 0,
                autoLoad: true,
            });

            me.selModel = Ext.create('Ext.selection.RowModel', { mode: 'SINGLE' });
            const getSel = () => me.selModel.getSelection()[0];

            const requireSel = () => {
                let rec = getSel();
                if (!rec) {
                    Ext.Msg.alert(L('Error'), L('Select an entry first'));
                    return null;
                }
                return rec;
            };

            const apiAction = (rec, action, confirmText, okText) => {
                let run = () => {
                    Proxmox.Utils.API2Request({
                        url: API_BASE(me.nodename) + '/mounts/' + rec.get('id') + '/' + action,
                        method: 'POST',
                        waitMsgTarget: me,
                        failure: function (response) {
                            Ext.Msg.alert(L('Error'), response.htmlStatus);
                            reloadGrid(me.grid);
                        },
                        success: function (response) {
                            let data = response.result.data || {};
                            if (data.warning) {
                                Ext.Msg.alert(L('Warning'), data.warning);
                            }
                            reloadGrid(me.grid);
                        },
                    });
                };
                if (confirmText) {
                    Ext.Msg.confirm(L('Confirm'), confirmText, function (btn) {
                        if (btn === 'yes') {
                            run();
                        }
                    });
                } else {
                    run();
                }
            };

            const openEdit = (rec, targetType) => {
                Ext.create('PVE.nas.MountEdit', {
                    autoShow: true,
                    nodename: me.nodename,
                    rec: rec,
                    targetType: targetType,
                    onDone: function () {
                        reloadGrid(me.grid);
                    },
                });
            };

            me.grid = Ext.create('Ext.grid.Panel', {
                border: 0,
                store: store,
                trailingBufferZone: 100,
                selModel: me.selModel,
                listeners: {
                    itemdblclick: function (grid, rec) {
                        openEdit(rec);
                    },
                },
                columns: [
                    {
                        text: 'ID',
                        dataIndex: 'id',
                        width: 120,
                    },
                    {
                        text: L('Type'),
                        dataIndex: 'type',
                        width: 60,
                        renderer: function (v) {
                            return v === 'cifs' ? 'SMB' : 'NFS';
                        },
                    },
                    {
                        text: L('Server'),
                        dataIndex: 'server',
                        width: 130,
                    },
                    {
                        text: L('Export / Share'),
                        width: 190,
                        renderer: function (v, meta, rec) {
                            return Ext.htmlEncode(
                                rec.get('type') === 'cifs' ? rec.get('share') : rec.get('export'),
                            );
                        },
                    },
                    {
                        text: L('Mount directory'),
                        dataIndex: 'target',
                        width: 170,
                    },
                    {
                        text: L('State'),
                        width: 160,
                        renderer: function (v, meta, rec) {
                            let st = stateInfo(rec.data);
                            meta.style = 'color:' + st.color;
                            return Ext.htmlEncode(st.text);
                        },
                    },
                    {
                        text: L('Usage'),
                        width: 160,
                        renderer: function (v, meta, rec) {
                            if (!rec.get('mounted') || rec.get('size') === undefined) {
                                return '';
                            }
                            return fmtSize(rec.get('used')) + ' / ' + fmtSize(rec.get('size'));
                        },
                    },
                    {
                        text: L('PVE storage'),
                        width: 130,
                        renderer: function (v, meta, rec) {
                            return rec.get('pve_storage')
                                ? Ext.htmlEncode(rec.get('storage_id') || rec.get('id'))
                                : '';
                        },
                    },
                    {
                        text: L('Info'),
                        flex: 1,
                        renderer: function (v, meta, rec) {
                            let d = rec.data;
                            let parts = [];
                            if (d.last_error && !d.mounted) {
                                parts.push(d.last_error);
                            }
                            if (d.retry_attempts > 0 && !d.mounted) {
                                parts.push('retry: ' + d.retry_attempts);
                            }
                            if (d.comment) {
                                parts.push(d.comment);
                            }
                            return Ext.htmlEncode(parts.join(' | '));
                        },
                    },
                ],
                dockedItems: [
                    {
                        xtype: 'toolbar',
                        dock: 'top',
                        items: [
                            {
                                text: L('Add NFS'),
                                iconCls: 'fa fa-fw fa-plus',
                                handler: function () {
                                    openEdit(null, 'nfs');
                                },
                            },
                            {
                                text: L('Add SMB'),
                                iconCls: 'fa fa-fw fa-plus',
                                handler: function () {
                                    openEdit(null, 'cifs');
                                },
                            },
                            {
                                text: L('Reload'),
                                iconCls: 'fa fa-fw fa-refresh',
                                handler: function () {
                                    reloadGrid(me.grid);
                                },
                            },
                            '-',
                            {
                                xtype: 'proxmoxButton',
                                text: L('Mount'),
                                iconCls: 'fa fa-fw fa-play',
                                disabled: true,
                                selModel: me.selModel,
                                enableFn: function (rec) {
                                    return !!rec && !rec.get('mounted');
                                },
                                handler: function () {
                                    let rec = requireSel();
                                    if (rec) {
                                        apiAction(rec, 'mount');
                                    }
                                },
                            },
                            {
                                xtype: 'proxmoxButton',
                                text: L('Unmount'),
                                iconCls: 'fa fa-fw fa-stop',
                                disabled: true,
                                selModel: me.selModel,
                                enableFn: function (rec) {
                                    return !!rec && !!rec.get('mounted');
                                },
                                handler: function () {
                                    let rec = requireSel();
                                    if (rec) {
                                        apiAction(
                                            rec,
                                            'unmount',
                                            Ext.String.format(
                                                L('Unmount {0} ({1})?'),
                                                rec.get('id'),
                                                rec.get('target'),
                                            ),
                                        );
                                    }
                                },
                            },
                            {
                                xtype: 'proxmoxButton',
                                text: L('Edit'),
                                iconCls: 'fa fa-fw fa-pencil',
                                disabled: true,
                                selModel: me.selModel,
                                enableFn: function (rec) {
                                    return !!rec;
                                },
                                handler: function () {
                                    let rec = requireSel();
                                    if (rec) {
                                        openEdit(rec);
                                    }
                                },
                            },
                            {
                                xtype: 'proxmoxButton',
                                text: L('Remove'),
                                iconCls: 'fa fa-fw fa-trash-o',
                                disabled: true,
                                selModel: me.selModel,
                                enableFn: function (rec) {
                                    return !!rec;
                                },
                                handler: function () {
                                    let rec = requireSel();
                                    if (!rec) {
                                        return;
                                    }
                                    Ext.Msg.confirm(
                                        L('Confirm'),
                                        Ext.String.format(
                                            L('Remove mount definition {0}?'),
                                            rec.get('id'),
                                        ),
                                        function (btn) {
                                            if (btn !== 'yes') {
                                                return;
                                            }
                                            Proxmox.Utils.API2Request({
                                                url:
                                                    API_BASE(me.nodename) +
                                                    '/mounts/' +
                                                    rec.get('id'),
                                                method: 'DELETE',
                                                waitMsgTarget: me,
                                                failure: function (response) {
                                                    Ext.Msg.alert(
                                                        L('Error'),
                                                        response.htmlStatus,
                                                    );
                                                },
                                                success: function () {
                                                    reloadGrid(me.grid);
                                                },
                                            });
                                        },
                                    );
                                },
                            },
                        ],
                    },
                ],
            });

            me.items = [me.grid];
            me.callParent();
        },
    });

    // ---------------------------------------------------------------------
    // Container bind mount point dialog
    // ---------------------------------------------------------------------

    Ext.define('PVE.nas.LxcMountDialog', {
        extend: 'Ext.window.Window',
        alias: 'widget.pveNasLxcMountDialog',

        width: 520,
        modal: true,
        resizable: false,
        bodyPadding: 10,

        nodename: undefined,
        vmid: undefined,
        rec: undefined, // existing mount point record (edit)

        initComponent: function () {
            let me = this;
            me.nodename = me.nodename || Proxmox.NodeName;
            me.isNew = !me.rec;

            let sourceCombo = Ext.create('Ext.form.field.ComboBox', {
                fieldLabel: L('Host path'),
                name: 'source',
                editable: true,
                forceSelection: false,
                allowBlank: false,
                queryMode: 'local',
                displayField: 'label',
                valueField: 'target',
                emptyText: '/mnt/nas',
                store: { fields: ['id', 'label', 'target', 'type'], data: [] },
                tpl: '<tpl for="."><div class="x-boundlist-item">{label:htmlEncode}</div></tpl>',
            });

            let targetField = Ext.create('Ext.form.field.Text', {
                fieldLabel: L('Path in container'),
                name: 'target',
                allowBlank: true,
                emptyText: L('default: same as host path'),
            });

            let mpField = Ext.create('Ext.form.field.Text', {
                fieldLabel: L('Mount point'),
                name: 'mp',
                allowBlank: true,
                emptyText: L('leave empty for automatic (mpN)'),
                disabled: !me.isNew,
            });

            let form = Ext.create('Ext.form.Panel', {
                border: 0,
                bodyStyle: 'background: transparent',
                defaults: { anchor: '100%', labelWidth: 140 },
                items: [
                    sourceCombo,
                    targetField,
                    mpField,
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: L('Read-only'),
                        name: 'ro',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: false,
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: L('Backup'),
                        name: 'backup',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: false,
                    },
                ],
            });

            let loadMounts = function (selectTarget) {
                Proxmox.Utils.API2Request({
                    url: API_BASE(me.nodename) + '/mounts',
                    method: 'GET',
                    failure: function () {},
                    success: function (response) {
                        let items = (response.result.data || [])
                            .filter((m) => m.enabled)
                            .map((m) => ({
                                id: m.id,
                                target: m.target,
                                label:
                                    m.id +
                                    ' (' +
                                    m.source_expected +
                                    ' -> ' +
                                    m.target +
                                    (m.mounted ? '' : ', ' + stateInfo(m).text) +
                                    ')',
                            }));
                        sourceCombo.getStore().loadData(items);
                        sourceCombo.setEmptyText(
                            items.length
                                ? '/mnt/nas'
                                : L('No NAS mounts yet - create one below'),
                        );
                        if (selectTarget) {
                            sourceCombo.setValue(selectTarget);
                            if (!targetField.getValue()) {
                                targetField.setValue(selectTarget);
                            }
                        }
                    },
                });
            };
            loadMounts();

            const createMount = function (type) {
                Ext.create('PVE.nas.MountEdit', {
                    autoShow: true,
                    nodename: me.nodename,
                    targetType: type,
                    onSaved: function (params) {
                        loadMounts(params.target);
                    },
                });
            };

            Ext.apply(me, {
                title: me.isNew
                    ? Ext.String.format(L('Add mount point to container {0}'), me.vmid)
                    : Ext.String.format(
                          L('Edit mount point {0} of container {1}'),
                          me.rec.get('key'),
                          me.vmid,
                      ),
                items: [form],
                buttons: [
                    {
                        text: L('Create NFS mount...'),
                        iconCls: 'fa fa-plus',
                        handler: function () {
                            createMount('nfs');
                        },
                    },
                    {
                        text: L('Create SMB mount...'),
                        iconCls: 'fa fa-plus',
                        handler: function () {
                            createMount('cifs');
                        },
                    },
                    '->',
                    {
                        text: L('Save'),
                        iconCls: 'fa fa-floppy-o',
                        handler: function () {
                            let v = form.getValues();
                            let params = {
                                source: v.source,
                                target: v.target || v.source,
                                ro: v.ro ? 1 : 0,
                                backup: v.backup ? 1 : 0,
                            };
                            if (v.mp) {
                                params.mp = v.mp;
                            } else if (!me.isNew) {
                                params.mp = me.rec.get('key');
                            }
                            Proxmox.Utils.API2Request({
                                url:
                                    API_BASE(me.nodename) +
                                    '/lxc/' +
                                    me.vmid +
                                    '/mountpoints',
                                method: 'POST',
                                params: params,
                                waitMsgTarget: me,
                                failure: function (response) {
                                    Ext.Msg.alert(L('Error'), response.htmlStatus);
                                },
                                success: function (response) {
                                    let data = response.result.data || {};
                                    let finish = function () {
                                        if (data.warning) {
                                            Ext.Msg.alert(L('Warning'), data.warning);
                                        }
                                        me.close();
                                    };
                                    if (data.restart_required) {
                                        Ext.Msg.confirm(
                                            L('Restart required'),
                                            L(
                                                'The container must be restarted for the mount point change to take effect. Restart now?',
                                            ),
                                            function (btn) {
                                                if (btn === 'yes') {
                                                    Proxmox.Utils.API2Request({
                                                        url:
                                                            '/nodes/' +
                                                            me.nodename +
                                                            '/lxc/' +
                                                            me.vmid +
                                                            '/status/reboot',
                                                        method: 'POST',
                                                        waitMsgTarget: me,
                                                        failure: function (resp) {
                                                            Ext.Msg.alert(
                                                                L('Error'),
                                                                resp.htmlStatus,
                                                            );
                                                            finish();
                                                        },
                                                        success: function () {
                                                            finish();
                                                        },
                                                    });
                                                } else {
                                                    finish();
                                                }
                                            },
                                        );
                                    } else {
                                        finish();
                                    }
                                },
                            });
                        },
                    },
                    {
                        text: L('Cancel'),
                        handler: function () {
                            me.close();
                        },
                    },
                ],
            });

            me.callParent();

            if (!me.isNew) {
                let d = me.rec.data;
                form.getForm().setValues({
                    source: d.source,
                    target: d.target || '',
                    mp: d.key,
                    ro: d.ro ? 1 : 0,
                    backup: d.backup ? 1 : 0,
                });
            }
            me.form = form;
            me.sourceCombo = sourceCombo;
        },
    });

    // ---------------------------------------------------------------------
    // QEMU VM: share a managed NAS mount via Virtiofs
    // ---------------------------------------------------------------------

    Ext.define('PVE.nas.QemuMountDialog', {
        extend: 'Ext.window.Window',
        alias: 'widget.pveNasQemuMountDialog',

        width: 580,
        modal: true,
        resizable: false,
        bodyPadding: 10,

        nodename: undefined,
        vmid: undefined,

        initComponent: function () {
            let me = this;
            me.nodename = me.nodename || Proxmox.NodeName;

            const mappingId = function (mountId) {
                return 'nas-' + (mountId || '');
            };

            let sourceCombo = Ext.create('Ext.form.field.ComboBox', {
                fieldLabel: L('Virtiofs shared directory'),
                name: 'id',
                editable: false,
                forceSelection: true,
                allowBlank: false,
                queryMode: 'local',
                displayField: 'label',
                valueField: 'id',
                emptyText: L('No NAS mounts available - create one below'),
                store: { fields: ['id', 'label', 'target'], data: [] },
                tpl: '<tpl for="."><div class="x-boundlist-item">{label:htmlEncode}</div></tpl>',
            });

            let cacheCombo = Ext.create('Ext.form.field.ComboBox', {
                fieldLabel: L('Cache mode'),
                name: 'cache',
                editable: false,
                forceSelection: true,
                allowBlank: false,
                queryMode: 'local',
                displayField: 'text',
                valueField: 'value',
                value: 'auto',
                store: {
                    fields: ['value', 'text'],
                    data: [
                        { value: 'auto', text: L('Automatic (auto)') },
                        { value: 'always', text: L('Always (always)') },
                        { value: 'metadata', text: L('Metadata only (metadata)') },
                        { value: 'never', text: L('Never (never)') },
                    ],
                },
            });

            let directIoBox = Ext.create('Ext.form.field.Checkbox', {
                fieldLabel: L('Direct I/O'),
                name: 'direct_io',
                inputValue: 1,
                uncheckedValue: 0,
                checked: false,
                boxLabel: L('honor O_DIRECT from guest applications'),
            });

            let hintBox = Ext.create('Ext.form.field.Display', {
                fieldLabel: L('Guest mount command'),
                value: '',
            });

            let updateHint = function () {
                let id = sourceCombo.getValue();
                if (!id) {
                    hintBox.setValue('');
                    return;
                }
                hintBox.setValue(
                    'mount -t virtiofs ' + mappingId(id) + ' /mnt/' + id,
                );
            };
            sourceCombo.on('change', updateHint);

            let form = Ext.create('Ext.form.Panel', {
                border: 0,
                bodyStyle: 'background: transparent',
                defaults: { anchor: '100%', labelWidth: 150 },
                items: [sourceCombo, cacheCombo, directIoBox, hintBox],
            });

            let loadMounts = function (selectId) {
                Proxmox.Utils.API2Request({
                    url: API_BASE(me.nodename) + '/mounts',
                    method: 'GET',
                    failure: function () {},
                    success: function (response) {
                        let items = (response.result.data || [])
                            .filter((m) => m.enabled)
                            .map((m) => ({
                                id: m.id,
                                target: m.target,
                                label:
                                    m.id +
                                    ' (' +
                                    m.source_expected +
                                    ' -> ' +
                                    m.target +
                                    (m.mounted ? '' : ', ' + stateInfo(m).text) +
                                    ')',
                            }));
                        sourceCombo.getStore().loadData(items);
                        if (selectId) {
                            sourceCombo.setValue(selectId);
                        }
                        updateHint();
                    },
                });
            };
            loadMounts();

            const createMount = function (type) {
                Ext.create('PVE.nas.MountEdit', {
                    autoShow: true,
                    nodename: me.nodename,
                    targetType: type,
                    onSaved: function (params) {
                        loadMounts(params.id);
                    },
                });
            };

            Ext.apply(me, {
                title: Ext.String.format(L('Share NAS mount with VM {0} (Virtiofs)'), me.vmid),
                items: [form],
                buttons: [
                    {
                        text: L('Create NFS mount...'),
                        iconCls: 'fa fa-plus',
                        handler: function () {
                            createMount('nfs');
                        },
                    },
                    {
                        text: L('Create SMB mount...'),
                        iconCls: 'fa fa-plus',
                        handler: function () {
                            createMount('cifs');
                        },
                    },
                    '->',
                    {
                        text: L('Save'),
                        iconCls: 'fa fa-floppy-o',
                        handler: function () {
                            let v = form.getValues();
                            if (!v.id) {
                                Ext.Msg.alert(L('Error'), L('Select a mount first'));
                                return;
                            }
                            Proxmox.Utils.API2Request({
                                url:
                                    API_BASE(me.nodename) +
                                    '/qemu/' +
                                    me.vmid +
                                    '/virtiofs',
                                method: 'POST',
                                params: {
                                    id: v.id,
                                    cache: v.cache || 'auto',
                                    direct_io: v.direct_io ? 1 : 0,
                                },
                                waitMsgTarget: me,
                                failure: function (response) {
                                    Ext.Msg.alert(L('Error'), response.htmlStatus);
                                },
                                success: function (response) {
                                    let data = response.result.data || {};
                                    let key = data.virtiofs || '';
                                    let dirid = data.dirid || mappingId(v.id);
                                    let msg;
                                    if (data.already) {
                                        msg = Ext.String.format(
                                            L('This mount is already shared with the VM as {0} (tag {1})'),
                                            key,
                                            dirid,
                                        );
                                    } else {
                                        msg = Ext.String.format(
                                            L('Added as {0} (tag {1}). In the Linux VM run: mount -t virtiofs {1} /mnt/{2}'),
                                            key,
                                            dirid,
                                            v.id,
                                        );
                                    }
                                    if (data.restart_required) {
                                        Ext.Msg.confirm(
                                            L('Restart required'),
                                            L(
                                                'Pending change: restart the VM to apply it. Restart now?',
                                            ),
                                            function (btn) {
                                                if (btn === 'yes') {
                                                    Proxmox.Utils.API2Request({
                                                        url:
                                                            '/nodes/' +
                                                            me.nodename +
                                                            '/qemu/' +
                                                            me.vmid +
                                                            '/status/reboot',
                                                        method: 'POST',
                                                        waitMsgTarget: me,
                                                        failure: function (resp) {
                                                            Ext.Msg.alert(
                                                                L('Error'),
                                                                resp.htmlStatus,
                                                            );
                                                            me.close();
                                                        },
                                                        success: function () {
                                                            me.close();
                                                        },
                                                    });
                                                } else {
                                                    me.close();
                                                }
                                            },
                                        );
                                    } else {
                                        Ext.Msg.alert(L('Info'), msg, function () {
                                            me.close();
                                        });
                                    }
                                },
                            });
                        },
                    },
                    {
                        text: L('Cancel'),
                        handler: function () {
                            me.close();
                        },
                    },
                ],
            });

            me.callParent();
            me.form = form;
            me.sourceCombo = sourceCombo;
        },
    });

    // ---------------------------------------------------------------------
    // Hooks into existing PVE views
    //
    // Plain prototype monkey-patching is used instead of Ext.define({override:})
    // because callParent() is not reliable inside ExtJS 7 overrides.
    // ---------------------------------------------------------------------

    function hookNodeConfig() {
        let cfgProto = window.PVE && PVE.panel && PVE.panel.Config && PVE.panel.Config.prototype;
        if (cfgProto && !cfgProto.__pvenasInsertNodesPatched) {
            // PVE.panel.Config::initComponent calls insertNodes(me.items) and
            // then deletes me.items before Ext.Container initialises the card
            // container. Injecting the tab inside insertNodes makes it a
            // regular, first-class tab (same lifecycle as PVE's own tabs).
            let origInsert = cfgProto.insertNodes;
            cfgProto.insertNodes = function (items) {
                try {
                    if (
                        this.__pvenasInjectNas &&
                        Ext.isArray(items) &&
                        !items.some((it) => it && it.itemId === 'nasMounts')
                    ) {
                        let nodename =
                            this.pveSelNode && this.pveSelNode.data && this.pveSelNode.data.node;
                        if (nodename) {
                            items.push({
                                xtype: 'pveNasMountsPanel',
                                itemId: 'nasMounts',
                                title: L('NAS Mounts'),
                                iconCls: 'fa fa-hdd-o',
                                groups: ['storage'],
                                nodename: nodename,
                            });
                        }
                    }
                } catch (e) {
                    console.error('pve-nas: cannot inject NAS Mounts tab', e);
                }
                return origInsert.call(this, items);
            };
            cfgProto.__pvenasInsertNodesPatched = true;
        }

        let proto = window.PVE && PVE.node && PVE.node.Config && PVE.node.Config.prototype;
        if (!proto || proto.__pvenasNodePatched) {
            return;
        }
        let orig = proto.initComponent;
        proto.initComponent = function () {
            this.__pvenasInjectNas = true;
            return orig.apply(this, arguments);
        };
        proto.__pvenasNodePatched = true;
    }

    function hookLxcResources() {
        let proto = window.PVE && PVE.lxc && PVE.lxc.RessourceView && PVE.lxc.RessourceView.prototype;
        if (!proto || proto.__pvenasLxcPatched) {
            return;
        }
        let orig = proto.initComponent;
        proto.initComponent = function () {
            let me = this;
            let rv = orig.apply(me, arguments);
            try {
                addLxcMenuItems(me);
            } catch (e) {
                console.error('pve-nas: cannot hook container resources', e);
            }
            return rv;
        };
        proto.__pvenasLxcPatched = true;
    }

    function addLxcMenuItems(me) {
        let nodename = me.pveSelNode && me.pveSelNode.data && me.pveSelNode.data.node;
        let vmid = me.pveSelNode && me.pveSelNode.data && me.pveSelNode.data.vmid;
        if (!nodename || !vmid) {
            return;
        }

        let tbar = me.getDockedItems && me.getDockedItems('toolbar[dock="top"]')[0];
        let addBtn =
            tbar &&
            tbar.items &&
            tbar.items.items &&
            tbar.items.items.find(function (it) {
                return it.menu && Ext.isFunction(it.menu.add);
            });
        if (!addBtn) {
            console.error('pve-nas: Add menu not found in container resources');
            return;
        }

        addBtn.menu.add({
            text: L('Mount point (NAS / bind)'),
            iconCls: 'fa fa-fw fa-hdd-o',
            handler: function () {
                Ext.create('PVE.nas.LxcMountDialog', {
                    autoShow: true,
                    nodename: nodename,
                    vmid: vmid,
                    listeners: {
                        destroy: function () {
                            me.reload();
                        },
                    },
                });
            },
        });

        addBtn.menu.add({
            text: L('Edit mount point (NAS / bind)'),
            iconCls: 'fa fa-fw fa-pencil',
            handler: function () {
                let rec =
                    me.selModel && me.selModel.getSelection && me.selModel.getSelection()[0];
                if (!rec) {
                    Ext.Msg.alert(L('Error'), L('Select a mount point entry first'));
                    return;
                }
                let key = String(rec.data.key || '');
                let value = String(rec.data.value || '');
                if (!/^mp\d+$/.test(key) || value.charAt(0) !== '/') {
                    Ext.Msg.alert(
                        L('Info'),
                        L('Only bind mount points (host paths) can be edited here'),
                    );
                    return;
                }
                let mp = {};
                value.split(',').forEach(function (part) {
                    let m = part.match(/^([a-z_]+)=(.+)$/);
                    if (m) {
                        mp[m[1]] = m[2];
                    } else if (part) {
                        mp.file = part;
                    }
                });
                Ext.create('PVE.nas.LxcMountDialog', {
                    autoShow: true,
                    nodename: nodename,
                    vmid: vmid,
                    rec: {
                        data: {
                            key: key,
                            source: mp.file,
                            target: mp.mp,
                            ro: mp.ro === '1',
                            backup: mp.backup === '1',
                        },
                        get: function (k) {
                            return this.data[k];
                        },
                    },
                    listeners: {
                        destroy: function () {
                            me.reload();
                        },
                    },
                });
            },
        });
    }

    function storageWizardEntries() {
        let desc = L(
            'Mount an NFS/SMB share with the pve-nas-mount plugin and register it as a PVE Directory storage',
        );
        let cap = Ext.state.Manager.get('GuiCap');
        let allocate =
            cap && cap.storage && cap.storage['Datastore.Allocate']
                ? undefined
                : L('Datastore.Allocate permission required');
        return [
            {
                kind: 'cifs',
                id: 'pvenas:cifs',
                text: L('NAS mount: SMB (pve-nas-mount)'),
                description: desc,
                keywords: 'nas smb cifs samba mount pve-nas-mount',
                iconCls: 'fa fa-fw fa-hdd-o',
                disabledReason: allocate,
            },
            {
                kind: 'nfs',
                id: 'pvenas:nfs',
                text: L('NAS mount: NFS (pve-nas-mount)'),
                description: desc,
                keywords: 'nas nfs mount pve-nas-mount',
                iconCls: 'fa fa-fw fa-hdd-o',
                disabledReason: allocate,
            },
        ];
    }

    function openNasMountFromStorage(view, type) {
        Ext.create('PVE.nas.MountEdit', {
            autoShow: true,
            nodename: (window.Proxmox && Proxmox.NodeName) || undefined,
            targetType: type,
            withStorage: true,
            onDone: function () {
                if (view && Ext.isFunction(view.reloadStore)) {
                    view.reloadStore();
                }
            },
        });
    }

    function hookDcStorage() {
        let viewProto =
            window.PVE && PVE.dc && PVE.dc.StorageView && PVE.dc.StorageView.prototype;
        if (!viewProto || viewProto.__pvenasStoragePatched) {
            return;
        }

        // PVE 9.3+ (AddWizard with an action list)
        if (Ext.isFunction(viewProto.addActions)) {
            let origActions = viewProto.addActions;
            viewProto.addActions = function () {
                let actions = origActions.apply(this, arguments) || [];
                try {
                    if (
                        !actions.some(function (a) {
                            return a && /^pvenas:/.test(a.id || '');
                        })
                    ) {
                        let entries = storageWizardEntries().map(function (e) {
                            return {
                                id: e.id,
                                category: 'network',
                                text: e.text,
                                description: e.description,
                                keywords: e.keywords,
                                iconCls: e.iconCls,
                                disabledReason: e.disabledReason,
                            };
                        });
                        actions.unshift.apply(actions, entries);
                    }
                } catch (e) {
                    console.error('pve-nas: cannot extend storage wizard actions', e);
                }
                return actions;
            };
        }

        // PVE 8.x / 9.2: a static "Add" menu on the storage grid toolbar
        let origInit = viewProto.initComponent;
        if (Ext.isFunction(origInit)) {
            viewProto.initComponent = function () {
                let me = this;
                let rv = origInit.apply(me, arguments);
                try {
                    let tbar =
                        me.getDockedItems && me.getDockedItems('toolbar[dock="top"]')[0];
                    let addBtn =
                        tbar &&
                        tbar.items &&
                        tbar.items.items &&
                        tbar.items.items.find(function (it) {
                            return it.menu && it.menu.items && Ext.isFunction(it.menu.insert);
                        });
                    if (addBtn && !addBtn.menu.__pvenasHooked) {
                        addBtn.menu.__pvenasHooked = true;
                        let items = storageWizardEntries().map(function (e) {
                            return {
                                text: e.text,
                                iconCls: e.iconCls,
                                handler: function () {
                                    openNasMountFromStorage(me, e.kind);
                                },
                            };
                        });
                        items.push({ xtype: 'menuseparator' });
                        addBtn.menu.insert(0, items);
                    }
                } catch (e) {
                    console.error('pve-nas: cannot extend storage add menu', e);
                }
                return rv;
            };
        }

        // PVE 9.3+: AddWizard type list -> open our dialog instead of a storage form
        let wizProto =
            window.PVE && PVE.storage && PVE.storage.AddWizard && PVE.storage.AddWizard.prototype;
        let openFromWizard = function (wizard, id) {
            if (!wizard || !wizard.storageView) {
                return false;
            }
            if (id !== 'pvenas:nfs' && id !== 'pvenas:cifs') {
                return false;
            }
            if (wizard.__pvenasLaunched) {
                return true;
            }
            wizard.__pvenasLaunched = true;
            openNasMountFromStorage(
                wizard.storageView,
                id === 'pvenas:cifs' ? 'cifs' : 'nfs',
            );
            wizard.close();
            return true;
        };
        if (wizProto && !wizProto.__pvenasGoNextPatched && Ext.isFunction(wizProto.goNext)) {
            let origGoNext = wizProto.goNext;
            wizProto.goNext = function () {
                let me = this;
                try {
                    // PVE's goNext() only knows storage types with a registered
                    // editor; route our synthetic ids from the Next button here.
                    if (me.typeTab) {
                        let tp = me.down('#wizcontent');
                        if (tp && tp.getActiveTab() === me.typeTab) {
                            let id = me.typeTab.selectedId();
                            if (openFromWizard(me, id)) {
                                return;
                            }
                        }
                    }
                } catch (e) {
                    console.error('pve-nas: cannot open mount dialog from storage wizard', e);
                }
                return origGoNext.apply(me, arguments);
            };
            wizProto.__pvenasGoNextPatched = true;
        }
        if (wizProto && !wizProto.__pvenasWizardPatched && Ext.isFunction(wizProto.initComponent)) {
            let origWizInit = wizProto.initComponent;
            wizProto.initComponent = function () {
                let me = this;
                let rv = origWizInit.apply(me, arguments);
                try {
                    if (me.typeTab && !me.typeTab.__pvenasWizardHooked) {
                        me.typeTab.__pvenasWizardHooked = true;
                        // double-click / Enter on a type entry
                        me.typeTab.on('choose', function (list, id) {
                            openFromWizard(me, id);
                        });
                    }
                } catch (e) {
                    console.error('pve-nas: cannot hook storage wizard', e);
                }
                return rv;
            };
            wizProto.__pvenasWizardPatched = true;
        }

        viewProto.__pvenasStoragePatched = true;
    }

    function hookQemuHardware() {
        let proto =
            window.PVE && PVE.qemu && PVE.qemu.HardwareView && PVE.qemu.HardwareView.prototype;
        if (!proto || proto.__pvenasQemuPatched) {
            return;
        }
        let origInit = proto.initComponent;
        if (!Ext.isFunction(origInit)) {
            return;
        }
        proto.initComponent = function () {
            let me = this;
            let rv = origInit.apply(me, arguments);
            try {
                let tbar = me.getDockedItems && me.getDockedItems('toolbar[dock="top"]')[0];
                let addBtn =
                    tbar &&
                    tbar.items &&
                    tbar.items.items &&
                    tbar.items.items.find(function (it) {
                        return it.menu && it.menu.items && Ext.isFunction(it.menu.insert);
                    });
                if (addBtn && !addBtn.menu.__pvenasQemuHooked) {
                    addBtn.menu.__pvenasQemuHooked = true;
                    addBtn.menu.insert(0, [
                        {
                            text: L('Mount NAS to VM (NFS / SMB, Virtiofs)'),
                            iconCls: 'fa fa-fw fa-hdd-o',
                            handler: function () {
                                let d = (me.pveSelNode && me.pveSelNode.data) || {};
                                Ext.create('PVE.nas.QemuMountDialog', {
                                    autoShow: true,
                                    nodename: d.node || Proxmox.NodeName,
                                    vmid: d.vmid,
                                    listeners: {
                                        destroy: function () {
                                            if (Ext.isFunction(me.reload)) {
                                                me.reload();
                                            }
                                        },
                                    },
                                });
                            },
                        },
                        { xtype: 'menuseparator' },
                    ]);
                }
            } catch (e) {
                console.error('pve-nas: cannot extend VM hardware add menu', e);
            }
            return rv;
        };
        proto.__pvenasQemuPatched = true;
    }

    hookNodeConfig();
    hookLxcResources();
    hookDcStorage();
    hookQemuHardware();
})();
