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
    'use strict';

    if (window.__PVENAS_LOADED__) {
        return;
    }
    window.__PVENAS_LOADED__ = true;

    const API_BASE = (node) => `/api2/json/nas/${node}`;

    const NATIVE_OPTIONS = 'vers=4.2,rw,soft,timeo=15,retrans=2';
    const CIFS_OPTIONS = 'vers=3.1.1,iocharset=utf8,file_mode=0777,dir_mode=0777,soft';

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
                return { text: gettext('Source mismatch'), color: '#e07a00' };
            }
            return { text: gettext('Mounted'), color: '#3da13d' };
        }
        if (!rec.enabled) {
            return { text: gettext('Disabled'), color: '#999' };
        }
        if (rec.paused) {
            return { text: gettext('Unmounted (paused)'), color: '#999' };
        }
        if (rec.gaveup) {
            return { text: gettext('Failed (gave up)'), color: '#c94a4a' };
        }
        if (rec.retry_attempts > 0) {
            return { text: gettext('Failed, retrying'), color: '#e07a00' };
        }
        return { text: gettext('Not mounted'), color: '#999' };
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
                fieldLabel: gettext('Export path'),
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
                fieldLabel: gettext('SMB share'),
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
                fieldLabel: gettext('Username'),
                name: 'username',
                allowBlank: true,
                hidden: !isCifs,
                disabled: !isCifs,
            });

            let passwordField = Ext.create('Ext.form.field.Text', {
                fieldLabel: gettext('Password'),
                name: 'password',
                inputType: 'password',
                allowBlank: true,
                hidden: !isCifs,
                disabled: !isCifs,
                emptyText: me.isNew ? '' : gettext('leave empty to keep stored password'),
            });

            let domainField = Ext.create('Ext.form.field.Text', {
                fieldLabel: gettext('Domain'),
                name: 'domain',
                allowBlank: true,
                hidden: !isCifs,
                disabled: !isCifs,
            });

            let form = Ext.create('Ext.form.Panel', {
                border: 0,
                bodyStyle: 'background: transparent',
                layout: 'anchor',
                defaults: { anchor: '100%', labelWidth: 130 },
                items: [
                    {
                        xtype: 'textfield',
                        fieldLabel: gettext('ID'),
                        name: 'id',
                        allowBlank: false,
                        regex: /^[a-z][a-z0-9_-]{0,20}$/,
                        regexText: gettext('lower case letter, digits, _ and -, max 21 chars'),
                        disabled: !me.isNew,
                        value: me.rec ? me.rec.get('id') : '',
                    },
                    {
                        xtype: 'textfield',
                        fieldLabel: gettext('Server'),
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
                        fieldLabel: gettext('Mount directory'),
                        name: 'target',
                        allowBlank: false,
                        emptyText: '/mnt/nas',
                    },
                    {
                        xtype: 'textfield',
                        fieldLabel: gettext('Mount options'),
                        name: 'options',
                        allowBlank: true,
                        emptyText: isCifs ? CIFS_OPTIONS : NATIVE_OPTIONS,
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: gettext('Enabled'),
                        name: 'enabled',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: true,
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: gettext('_netdev'),
                        name: 'netdev',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: true,
                        boxLabel: gettext('wait for network'),
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: gettext('nofail'),
                        name: 'nofail',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: true,
                        boxLabel: gettext('do not block boot when unavailable'),
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: gettext('Automount'),
                        name: 'automount',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: false,
                        boxLabel: gettext('x-systemd.automount (mount on first access)'),
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: gettext('Auto retry'),
                        name: 'retry_enabled',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: true,
                    },
                    {
                        xtype: 'numberfield',
                        fieldLabel: gettext('Retry interval (s)'),
                        name: 'retry_interval',
                        minValue: 5,
                        maxValue: 3600,
                        value: 30,
                    },
                    {
                        xtype: 'numberfield',
                        fieldLabel: gettext('Max retries (0=unlimited)'),
                        name: 'retry_max',
                        minValue: 0,
                        maxValue: 1000,
                        value: 0,
                    },
                    {
                        xtype: 'textfield',
                        fieldLabel: gettext('Comment'),
                        name: 'comment',
                        allowBlank: true,
                    },
                ],
            });

            let statusBox = Ext.create('Ext.form.field.Display', {
                fieldLabel: gettext('Status'),
                value: '',
                hidden: true,
            });
            form.add(statusBox);

            let showResult = function (res, isError) {
                let msg = res.message || (isError ? res.htmlStatus : '') || '';
                statusBox.setValue(msg);
                statusBox.setHidden(!msg);
                if (isError || res.ok === 0 || (res.ok === false)) {
                    Ext.Msg.alert(gettext('Connection test'), msg || gettext('failed'));
                }
            };

            let discoverBtn = Ext.create('Ext.button.Button', {
                text: gettext('Discover'),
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
                                    gettext('{0} entries found'),
                                    (data.items || []).length,
                                ),
                            });
                        },
                    });
                },
            });

            let testBtn = Ext.create('Ext.button.Button', {
                text: gettext('Test connection'),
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
                            showResult(response.result.data);
                        },
                    });
                },
            });

            Ext.apply(me, {
                title: me.isNew
                    ? me.mtype === 'cifs'
                        ? gettext('Add SMB mount')
                        : gettext('Add NFS mount')
                    : Ext.String.format(gettext('Edit mount {0}'), me.rec.get('id')),
                items: [form],
                buttons: [
                    discoverBtn,
                    testBtn,
                    '->',
                    {
                        text: gettext('Save'),
                        iconCls: 'fa fa-floppy-o',
                        handler: function () {
                            let v = form.getValues();
                            let params = {
                                type: me.mtype,
                                server: v.server,
                                target: v.target,
                                options: v.options || '',
                                enabled: v.enabled ? 1 : 0,
                                netdev: v.netdev ? 1 : 0,
                                nofail: v.nofail ? 1 : 0,
                                automount: v.automount ? 1 : 0,
                                retry_enabled: v.retry_enabled ? 1 : 0,
                                retry_interval: v.retry_interval,
                                retry_max: v.retry_max,
                                comment: v.comment || '',
                            };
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
                                    Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                                },
                                success: function (response) {
                                    let data = response.result.data || {};
                                    if (data.warning) {
                                        Ext.Msg.alert(gettext('Warning'), data.warning);
                                    }
                                    me.afterSave();
                                    me.close();
                                },
                            });
                        },
                    },
                    {
                        text: gettext('Cancel'),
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
                    options: d.options || '',
                    enabled: d.enabled ? 1 : 0,
                    netdev: d.netdev ? 1 : 0,
                    nofail: d.nofail ? 1 : 0,
                    automount: d.automount ? 1 : 0,
                    retry_enabled: d.retry && d.retry.enabled ? 1 : 0,
                    retry_interval: d.retry ? d.retry.interval : 30,
                    retry_max: d.retry ? d.retry.max : 0,
                    comment: d.comment || '',
                });
                if (d.export) {
                    exportCombo.getStore().loadData([{ export: d.export }]);
                }
                if (d.share) {
                    shareCombo.getStore().loadData([{ share: d.share }]);
                }
            }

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
                ],
                proxy: {
                    type: 'ajax',
                    url: API_BASE(me.nodename) + '/mounts',
                    reader: { type: 'json', rootProperty: 'data' },
                },
                autoLoad: true,
            });

            me.selModel = Ext.create('Ext.selection.RowModel', { mode: 'SINGLE' });
            const getSel = () => me.selModel.getSelection()[0];

            const requireSel = () => {
                let rec = getSel();
                if (!rec) {
                    Ext.Msg.alert(gettext('Error'), gettext('Select an entry first'));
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
                            Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                            reloadGrid(me.grid);
                        },
                        success: function (response) {
                            let data = response.result.data || {};
                            if (data.warning) {
                                Ext.Msg.alert(gettext('Warning'), data.warning);
                            }
                            reloadGrid(me.grid);
                        },
                    });
                };
                if (confirmText) {
                    Ext.Msg.confirm(gettext('Confirm'), confirmText, function (btn) {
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
                        text: gettext('Type'),
                        dataIndex: 'type',
                        width: 60,
                        renderer: function (v) {
                            return v === 'cifs' ? 'SMB' : 'NFS';
                        },
                    },
                    {
                        text: gettext('Server'),
                        dataIndex: 'server',
                        width: 130,
                    },
                    {
                        text: gettext('Export / Share'),
                        width: 190,
                        renderer: function (v, meta, rec) {
                            return Ext.htmlEncode(
                                rec.get('type') === 'cifs' ? rec.get('share') : rec.get('export'),
                            );
                        },
                    },
                    {
                        text: gettext('Mount directory'),
                        dataIndex: 'target',
                        width: 170,
                    },
                    {
                        text: gettext('State'),
                        width: 160,
                        renderer: function (v, meta, rec) {
                            let st = stateInfo(rec.data);
                            meta.style = 'color:' + st.color;
                            return Ext.htmlEncode(st.text);
                        },
                    },
                    {
                        text: gettext('Usage'),
                        width: 160,
                        renderer: function (v, meta, rec) {
                            if (!rec.get('mounted') || rec.get('size') === undefined) {
                                return '';
                            }
                            return fmtSize(rec.get('used')) + ' / ' + fmtSize(rec.get('size'));
                        },
                    },
                    {
                        text: gettext('Info'),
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
                                text: gettext('Add NFS'),
                                iconCls: 'fa fa-fw fa-plus',
                                handler: function () {
                                    openEdit(null, 'nfs');
                                },
                            },
                            {
                                text: gettext('Add SMB'),
                                iconCls: 'fa fa-fw fa-plus',
                                handler: function () {
                                    openEdit(null, 'cifs');
                                },
                            },
                            {
                                text: gettext('Reload'),
                                iconCls: 'fa fa-fw fa-refresh',
                                handler: function () {
                                    reloadGrid(me.grid);
                                },
                            },
                            '-',
                            {
                                xtype: 'proxmoxButton',
                                text: gettext('Mount'),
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
                                text: gettext('Unmount'),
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
                                                gettext('Unmount {0} ({1})?'),
                                                rec.get('id'),
                                                rec.get('target'),
                                            ),
                                        );
                                    }
                                },
                            },
                            {
                                xtype: 'proxmoxButton',
                                text: gettext('Edit'),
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
                                text: gettext('Remove'),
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
                                        gettext('Confirm'),
                                        Ext.String.format(
                                            gettext('Remove mount definition {0}?'),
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
                                                        gettext('Error'),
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
                fieldLabel: gettext('Host path'),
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
                fieldLabel: gettext('Path in container'),
                name: 'target',
                allowBlank: true,
                emptyText: gettext('default: same as host path'),
            });

            let mpField = Ext.create('Ext.form.field.Text', {
                fieldLabel: gettext('Mount point'),
                name: 'mp',
                allowBlank: true,
                emptyText: gettext('leave empty for automatic (mpN)'),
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
                        fieldLabel: gettext('Read-only'),
                        name: 'ro',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: false,
                    },
                    {
                        xtype: 'checkboxfield',
                        fieldLabel: gettext('Backup'),
                        name: 'backup',
                        inputValue: 1,
                        uncheckedValue: 0,
                        checked: false,
                    },
                ],
            });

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
                            label: m.id + ' (' + m.source_expected + ' -> ' + m.target + ')',
                        }));
                    sourceCombo.getStore().loadData(items);
                    if (me.isNew && items.length && !sourceCombo.getValue()) {
                        // no auto-select, user picks
                    }
                },
            });

            Ext.apply(me, {
                title: me.isNew
                    ? Ext.String.format(gettext('Add mount point to container {0}'), me.vmid)
                    : Ext.String.format(
                          gettext('Edit mount point {0} of container {1}'),
                          me.rec.get('key'),
                          me.vmid,
                      ),
                items: [form],
                buttons: [
                    '->',
                    {
                        text: gettext('Save'),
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
                                    Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                                },
                                success: function (response) {
                                    let data = response.result.data || {};
                                    let finish = function () {
                                        if (data.warning) {
                                            Ext.Msg.alert(gettext('Warning'), data.warning);
                                        }
                                        me.close();
                                    };
                                    if (data.restart_required) {
                                        Ext.Msg.confirm(
                                            gettext('Restart required'),
                                            gettext(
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
                                                                gettext('Error'),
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
                        text: gettext('Cancel'),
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
    // Overrides
    // ---------------------------------------------------------------------

    Ext.define('PVE.nas.NodeConfigOverride', {
        override: 'PVE.node.Config',

        initComponent: function () {
            let me = this;
            me.callParent();

            let nodename = me.pveSelNode && me.pveSelNode.data && me.pveSelNode.data.node;
            if (!nodename) {
                return;
            }

            try {
                me.items = [
                    {
                        xtype: 'pveNasMountsPanel',
                        itemId: 'nasMounts',
                        title: gettext('NAS Mounts'),
                        iconCls: 'fa fa-hdd-o',
                        nodename: nodename,
                    },
                ];
                me.insertNodes(me.items);
                delete me.items;
            } catch (e) {
                console.error('pve-nas: cannot add node tab', e);
            }
        },
    });

    Ext.define('PVE.nas.LxcResourcesOverride', {
        override: 'PVE.lxc.RessourceView',

        initComponent: function () {
            let me = this;
            me.callParent();

            try {
                let nodename = me.pveSelNode.data.node;
                let vmid = me.pveSelNode.data.vmid;
                let tbar = me.getDockedItems('toolbar[dock="top"]')[0];
                let addBtn =
                    tbar &&
                    tbar.items &&
                    tbar.items.items &&
                    tbar.items.items.find(function (it) {
                        return it.menu && it.menu.add;
                    });
                if (!addBtn) {
                    console.error('pve-nas: Add menu not found in lxc resources');
                    return;
                }

                addBtn.menu.add({
                    text: gettext('Mount point (NAS / bind)'),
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
                    text: gettext('Edit mount point (NAS / bind)'),
                    iconCls: 'fa fa-fw fa-pencil',
                    handler: function () {
                        let rec =
                            me.selModel &&
                            me.selModel.getSelection &&
                            me.selModel.getSelection()[0];
                        if (!rec) {
                            Ext.Msg.alert(
                                gettext('Error'),
                                gettext('Select a mount point entry first'),
                            );
                            return;
                        }
                        let key = String(rec.data.key || '');
                        let value = String(rec.data.value || '');
                        if (!/^mp\d+$/.test(key) || value.charAt(0) !== '/') {
                            Ext.Msg.alert(
                                gettext('Info'),
                                gettext('Only bind mount points (host paths) can be edited here'),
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
            } catch (e) {
                console.error('pve-nas: cannot hook lxc resources', e);
            }
        },
    });
})();
