/*
 * Hotte Lab Tools for Proxmox VE - Host Backup (proxmox-backup-client -> PBS)
 *
 * Backs up host paths (/etc incl. network/interfaces, /etc/pve, /root, ...)
 * to a Proxmox Backup Server, on a schedule managed by the plugin
 * (systemd timer) or on demand. Lists snapshots and restores single archives
 * into a separate folder.
 *
 * Integrates into: Node -> "Host Backup" tab
 * API endpoints:
 *   GET  /nodes/{node}/homelab-tools/host-backup-status
 *   POST /nodes/{node}/homelab-tools/host-backup-config
 *   POST /nodes/{node}/homelab-tools/host-backup-test
 *   GET  /nodes/{node}/homelab-tools/host-backup-fingerprint
 *   POST /nodes/{node}/homelab-tools/host-backup-run        (task)
 *   GET  /nodes/{node}/homelab-tools/host-backup-snapshots
 *   POST /nodes/{node}/homelab-tools/host-backup-restore    (task)
 *   GET  /nodes/{node}/homelab-tools/host-backup-key
 */

Ext.define('PVE.homelab.HostBackupPanel', {
    extend: 'Ext.grid.Panel',
    alias: 'widget.pveHomelabHostBackup',

    title: gettext('Host Backup (Proxmox Backup Server)'),
    scrollable: true,

    viewConfig: { stripeRows: true, deferEmptyText: false },
    emptyText: gettext('No host backups found on the PBS yet.'),

    store: {
        fields: ['snapshot', 'time', 'size', 'archives', 'encrypted', 'protected', 'verified', 'comment'],
        sorters: [{ property: 'time', direction: 'DESC' }],
        data: [],
    },

    columns: [
        {
            text: gettext('Backup time'),
            dataIndex: 'time',
            width: 170,
            renderer: function(v) { return PVE.homelab.formatTime(v); },
        },
        {
            text: gettext('Archives'),
            dataIndex: 'archives',
            flex: 2,
            renderer: function(v) { return Ext.htmlEncode((v || []).join(', ')); },
        },
        {
            text: gettext('Size'),
            dataIndex: 'size',
            width: 110,
            renderer: function(v) { return v ? Proxmox.Utils.format_size(v) : '-'; },
        },
        {
            text: gettext('Encrypted'),
            dataIndex: 'encrypted',
            width: 90,
            renderer: Proxmox.Utils.format_boolean,
        },
        {
            text: gettext('Verified'),
            dataIndex: 'verified',
            width: 90,
            renderer: function(v) { return v ? Ext.htmlEncode(v) : '-'; },
        },
        {
            text: gettext('Snapshot'),
            dataIndex: 'snapshot',
            flex: 2,
            renderer: Ext.htmlEncode,
        },
    ],

    tbar: [
        // disabled state is set in init(): class bodies are evaluated once at script load,
        // before (or for another user than) the current login
        { text: gettext('Configure'), iconCls: 'fa fa-cogs', handler: 'onConfigure', itemId: 'cfgBtn',
            disabled: true, tooltip: gettext('Only root@pam (the settings decide which host files are sent where).') },
        { text: gettext('Back up now'), iconCls: 'fa fa-floppy-o', itemId: 'runBtn', disabled: true, handler: 'onRun' },
        { text: gettext('Test connection'), iconCls: 'fa fa-plug', itemId: 'testBtn', disabled: true, handler: 'onTest' },
        '-',
        { text: gettext('Restore archive'), iconCls: 'fa fa-undo', itemId: 'restoreBtn', disabled: true, handler: 'onRestore' },
        { text: gettext('Export key'), iconCls: 'fa fa-key', itemId: 'keyBtn', disabled: true, handler: 'onExportKey',
            tooltip: gettext('Only root@pam') },
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
    ],

    dockedItems: [
        {
            xtype: 'component',
            dock: 'top',
            itemId: 'statusContent',
            padding: '10 15',
            html: '<i class="fa fa-spinner fa-spin"></i> ' + gettext('Loading...'),
        },
    ],

    listeners: {
        selectionchange: function(sm, sel) {
            this.down('#restoreBtn')?.setDisabled(!sel.length);
        },
    },

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            view.down('#cfgBtn').setDisabled(Proxmox.UserName !== 'root@pam');
            this.loadStatus();
        },

        api: function(path) {
            return PVE.homelab.api(this.getView(), path);
        },

        setStatus: function(html) {
            this.getView().down('#statusBar')?.setHtml(html);
        },

        loadStatus: function() {
            var me = this;
            Proxmox.Utils.API2Request({
                url: me.api('host-backup-status'),
                method: 'GET',
                success: function(response) {
                    me.status = response.result.data;
                    me.renderStatus(me.status);
                },
                failure: function(response) {
                    me.getView().down('#statusContent').setHtml(PVE.homelab.hint(PVE.homelab.errText(response), 'error'));
                },
            });
        },

        renderStatus: function(s) {
            var me = this;
            var view = me.getView();
            var cfg = s.config || {};
            var html = [];
            var ready = s.configured && s.secret_set && s.client_installed;

            view.down('#runBtn').setDisabled(!ready);
            view.down('#testBtn').setDisabled(!ready);
            view.down('#keyBtn').setDisabled(!s.key_present || Proxmox.UserName !== 'root@pam');

            if (!s.client_installed) {
                html.push(PVE.homelab.hint(gettext('proxmox-backup-client is not installed: apt install proxmox-backup-client'), 'error'));
            }
            if (!s.configured) {
                html.push(PVE.homelab.hint(gettext('No backup target configured yet. Use "Configure" to enter your Proxmox Backup Server and choose the paths.'), 'info'));
                view.down('#statusContent').setHtml(html.join(''));
                view.getStore().removeAll();
                return;
            }

            var schedText, schedColor;
            if (cfg.schedule_enabled && s.timer_active) {
                schedText = cfg.schedule + ' — ' + gettext('next') + ': ' + PVE.homelab.formatTime(s.next_run);
                schedColor = '#27ae60';
            } else if (cfg.schedule_enabled) {
                schedText = cfg.schedule + ' — ' + gettext('timer not active');
                schedColor = '#e74c3c';
            } else {
                schedText = gettext('manual only');
                schedColor = '#e67e22';
            }

            var last = s.last;
            var lastText = gettext('never');
            var lastColor = '#999';
            if (last) {
                lastText = PVE.homelab.formatTime(last.end || last.start) + ' — ' +
                    ({ ok: gettext('OK'), warning: gettext('OK with warnings'), error: gettext('failed'), running: gettext('running') }[last.status] || last.status);
                lastColor = { ok: '#27ae60', warning: '#e67e22', error: '#e74c3c', running: '#3498db' }[last.status] || '#999';
            }

            html.push('<div style="display: flex; gap: 12px; flex-wrap: wrap;">');
            html.push(PVE.homelab.card(gettext('Target'), s.repository + (cfg.namespace ? ' (ns ' + cfg.namespace + ')' : '') +
                (cfg['secret-storage'] ? ' - ' + Ext.String.format(gettext('password of storage {0}'), cfg['secret-storage']) : ''), 'fa-database', '#3498db'));
            html.push(PVE.homelab.card(gettext('Schedule'), schedText, 'fa-clock-o', schedColor));
            html.push(PVE.homelab.card(gettext('Last backup'), lastText, 'fa-history', lastColor));
            html.push(PVE.homelab.card(gettext('Encryption'), cfg.encrypt ? (s.key_present ? gettext('on') : gettext('key missing!')) : gettext('off'),
                cfg.encrypt ? 'fa-lock' : 'fa-unlock', cfg.encrypt ? (s.key_present ? '#27ae60' : '#e74c3c') : '#999'));
            html.push('</div>');

            html.push('<div style="margin-top: 10px; color: #888;"><b>' + gettext('Archives') + ':</b> ' +
                (s.archives || []).map(function(a) {
                    return Ext.htmlEncode(a.path) + ' <span style="color: #999;">(' + Ext.htmlEncode(a.archive) + ')</span>';
                }).join(', ') + '</div>');

            if (!s.secret_set) {
                html.push(PVE.homelab.hint(cfg['secret-storage']
                    ? Ext.String.format(gettext('The PBS storage "{0}" no longer exists or has no stored password. Open "Configure" and choose a storage or enter a password.'), cfg['secret-storage'])
                    : gettext('No password / token secret stored. Open "Configure" and enter it.'), 'warn'));
            }
            if (last && last.status === 'error' && last.message) {
                html.push(PVE.homelab.hint(gettext('Last backup failed') + ': ' + last.message, 'error'));
            }
            if (cfg.encrypt && s.key_present) {
                html.push(PVE.homelab.hint(gettext('Backups are encrypted. Keep a copy of the key outside this host ("Export key") - without it nothing can be restored.'), 'info'));
            }

            view.down('#statusContent').setHtml(html.join(''));
            if (ready) {
                me.loadSnapshots();
            }
        },

        loadSnapshots: function() {
            var me = this;
            var view = me.getView();
            Proxmox.Utils.API2Request({
                url: me.api('host-backup-snapshots'),
                method: 'GET',
                timeout: 90000,
                success: function(response) {
                    view.getStore().loadData(response.result.data || []);
                },
                failure: function(response) {
                    view.getStore().removeAll();
                    me.setStatus(PVE.homelab.resultHtml(false, PVE.homelab.errText(response)));
                },
            });
        },

        onRefresh: function() {
            this.setStatus('');
            this.loadStatus();
        },

        // ---- Configure ----

        onConfigure: function() {
            var me = this;
            var s = me.status || {};
            var cfg = s.config || {};
            var isNew = !s.configured;
            var current = {};
            (isNew ? [] : cfg.paths || []).forEach(function(p) { current[p] = true; });

            var suggested = s.suggested_paths || [];
            var checks = suggested.map(function(sp) {
                return {
                    xtype: 'checkbox',
                    name: 'suggested',
                    inputValue: sp.path,
                    checked: isNew ? !!sp['default'] : !!current[sp.path],
                    boxLabel: '<b>' + Ext.htmlEncode(sp.path) + '</b> <span style="color: #888;">' + Ext.htmlEncode(sp.label) + '</span>',
                };
            });
            var suggestedSet = {};
            suggested.forEach(function(sp) { suggestedSet[sp.path] = true; });
            var extraPaths = (cfg.paths || []).filter(function(p) { return !suggestedSet[p]; });

            var keepField = function(name, label) {
                return { xtype: 'proxmoxintegerfield', name: 'keep-' + name, fieldLabel: label, minValue: 1, value: cfg['keep-' + name], emptyText: gettext('not set') };
            };

            var win = PVE.homelab.formWindow(gettext('Host Backup settings'), 720, [
                {
                    xtype: 'tabpanel',
                    deferredRender: false,
                    plain: true,
                    defaults: { bodyPadding: 10, layout: 'anchor', defaults: { anchor: '100%', labelWidth: 160 } },
                    items: [
                        {
                            title: gettext('Backup Server'),
                            items: [
                                {
                                    xtype: 'combobox', itemId: 'pbsStorage', fieldLabel: gettext('Copy from PBS storage'),
                                    submitValue: false, editable: false, queryMode: 'local', forceSelection: true,
                                    displayField: 'text', valueField: 'storage', value: cfg['secret-storage'] || null,
                                    emptyText: gettext('loading...'),
                                    store: { fields: ['storage', 'text'], data: [] },
                                    listeners: {
                                        afterrender: function(combo) {
                                            Proxmox.Utils.API2Request({
                                                url: me.api('host-backup-pbs-storages'),
                                                method: 'GET',
                                                success: function(r) {
                                                    var list = r.result.data || [];
                                                    combo.pbsList = {};
                                                    list.forEach(function(st) {
                                                        combo.pbsList[st.storage] = st;
                                                        st.text = st.storage + ' (' + st.server + ' / ' + st.datastore + ')' +
                                                            (st.disabled ? ' - ' + gettext('disabled') : '');
                                                    });
                                                    combo.getStore().loadData(list);
                                                    combo.setEmptyText(list.length ? gettext('optional - fills the fields below')
                                                        : gettext('no PBS storage under Datacenter -> Storage'));
                                                    combo.setDisabled(!list.length);
                                                    if (cfg['secret-storage']) { combo.setValue(cfg['secret-storage']); }
                                                },
                                                failure: function(r) {
                                                    combo.setEmptyText(gettext('not available') + ': ' + PVE.homelab.errText(r));
                                                    combo.setDisabled(true);
                                                },
                                            });
                                        },
                                        select: function(combo, rec) {
                                            var st = (combo.pbsList || {})[rec.get('storage')];
                                            if (!st) { return; }
                                            var form = combo.up('form').getForm();
                                            form.findField('server').setValue(st.server);
                                            form.findField('port').setValue(st.port || 8007);
                                            form.findField('datastore').setValue(st.datastore);
                                            form.findField('namespace').setValue(st.namespace);
                                            form.findField('username').setValue(st.username);
                                            form.findField('fingerprint').setValue(st.fingerprint);
                                            var secret = form.findField('secret');
                                            var link = form.findField('secret-storage');
                                            if (st.password_set) {
                                                link.setValue(st.storage);
                                                secret.setValue('');
                                                secret.allowBlank = true;
                                                secret.setEmptyText(Ext.String.format(gettext('use the password of storage {0}'), st.storage));
                                            } else {
                                                link.setValue('');
                                                secret.allowBlank = !!s.secret_set && !cfg['secret-storage'];
                                                secret.setEmptyText(gettext('storage has no stored password - enter it'));
                                            }
                                            secret.validate();
                                            combo.up('form').down('#pbsHint').setHtml('<div style="color: #888; margin: -4px 0 8px 165px;">' +
                                                gettext('Copied. The password stays on the host and is read from the storage at every run. Enter an own password to use a separate user or API token instead.') +
                                                (st.encrypted ? '<br>' + gettext('The storage uses encryption: the host backup keeps its own key (tick Encryption below), so it does not depend on the key of your guest backups.') : '') +
                                                '</div>');
                                        },
                                    },
                                },
                                { xtype: 'component', itemId: 'pbsHint', html: '' },
                                { xtype: 'hiddenfield', name: 'secret-storage', value: cfg['secret-storage'] || '' },
                                { xtype: 'textfield', name: 'server', fieldLabel: gettext('Server'), value: cfg.server, allowBlank: false, emptyText: 'pbs.example.lan or 192.168.1.10' },
                                { xtype: 'proxmoxintegerfield', name: 'port', fieldLabel: gettext('Port'), value: cfg.port || 8007, minValue: 1, maxValue: 65535 },
                                { xtype: 'textfield', name: 'datastore', fieldLabel: gettext('Datastore'), value: cfg.datastore, allowBlank: false },
                                { xtype: 'textfield', name: 'namespace', fieldLabel: gettext('Namespace'), value: cfg.namespace, emptyText: gettext('root namespace') },
                                { xtype: 'textfield', name: 'username', fieldLabel: gettext('User or API token'), value: cfg.username, allowBlank: false, emptyText: 'backup@pbs or backup@pbs!pve-host' },
                                {
                                    xtype: 'textfield', name: 'secret', inputType: 'password', fieldLabel: gettext('Password / token secret'),
                                    allowBlank: !isNew || !!s.secret_set,
                                    emptyText: cfg['secret-storage'] ? Ext.String.format(gettext('use the password of storage {0}'), cfg['secret-storage'])
                                        : s.secret_set ? gettext('unchanged') : '',
                                    listeners: {
                                        change: function(f, v) {
                                            // an own password replaces the link to the storage password
                                            if (v) { f.up('form').getForm().findField('secret-storage').setValue(''); }
                                        },
                                    },
                                },
                                {
                                    xtype: 'fieldcontainer', fieldLabel: gettext('Fingerprint'), layout: 'hbox',
                                    items: [
                                        { xtype: 'textfield', name: 'fingerprint', itemId: 'fpField', flex: 1, value: cfg.fingerprint, emptyText: gettext('only needed for self-signed certificates') },
                                        {
                                            xtype: 'button', text: gettext('Read'), margin: '0 0 0 5',
                                            handler: function(btn) {
                                                var form = btn.up('form').getForm();
                                                var server = form.findField('server').getValue();
                                                if (!server) { return; }
                                                Proxmox.Utils.API2Request({
                                                    url: me.api('host-backup-fingerprint'),
                                                    method: 'GET',
                                                    params: { server: server, port: form.findField('port').getValue() || 8007 },
                                                    success: function(r) {
                                                        var fp = r.result.data.fingerprint;
                                                        Ext.Msg.confirm(gettext('Fingerprint'),
                                                            gettext('Compare with the fingerprint on the PBS dashboard ("Show Fingerprint") before you trust it:') +
                                                            '<br><br><code>' + Ext.htmlEncode(fp) + '</code><br><br>' + gettext('Use this fingerprint?'),
                                                            function(b) { if (b === 'yes') { btn.up('fieldcontainer').down('#fpField').setValue(fp); } });
                                                    },
                                                    failure: function(r) { Ext.Msg.alert(gettext('Error'), r.htmlStatus); },
                                                });
                                            },
                                        },
                                    ],
                                },
                                { xtype: 'textfield', name: 'backup-id', fieldLabel: gettext('Backup ID'), value: cfg['backup-id'], emptyText: PVE.homelab.getNode(me.getView()) },
                                {
                                    xtype: 'proxmoxcheckbox', name: 'encrypt', fieldLabel: gettext('Encryption'), checked: !!cfg.encrypt,
                                    uncheckedValue: 0, inputValue: 1, boxLabel: gettext('client-side encryption (key is created on save - export it!)'),
                                },
                                {
                                    xtype: 'component',
                                    html: '<div style="color: #888; margin-top: 8px;">' +
                                        gettext('Tip: create an API token on the PBS with the role DatastoreBackup on the datastore (plus Datastore.Prune if the retention below is used).') +
                                        '</div>',
                                },
                            ],
                        },
                        {
                            title: gettext('Paths'),
                            items: [
                                { xtype: 'component', html: '<div style="color: #888; margin-bottom: 6px;">' + gettext('Each path becomes its own archive. Mount points inside a path (e.g. /etc/pve inside /etc) are not included - select them separately.') + '</div>' },
                                { xtype: 'fieldcontainer', itemId: 'suggestedBox', layout: 'anchor', items: checks },
                                {
                                    xtype: 'textareafield', name: 'extra_paths', fieldLabel: gettext('Additional paths'), height: 80,
                                    value: extraPaths.join('\n'), emptyText: gettext('one absolute path per line, e.g. /srv/scripts'),
                                },
                                {
                                    xtype: 'textareafield', name: 'excludes', fieldLabel: gettext('Exclude patterns'), height: 70,
                                    value: (isNew ? s.default_excludes || [] : cfg.excludes || []).join('\n'), emptyText: '*.tmp',
                                },
                                {
                                    xtype: 'component',
                                    html: '<div style="color: #888;">' +
                                        gettext('Patterns apply to every archive and are relative to the archive root: /.cache excludes /root/.cache in root.pxar, /root/.cache matches nothing.') +
                                        '</div>',
                                },
                            ],
                        },
                        {
                            title: gettext('Schedule & Retention'),
                            items: [
                                {
                                    xtype: 'proxmoxcheckbox', name: 'schedule_enabled', fieldLabel: gettext('Scheduled backup'),
                                    checked: isNew ? true : !!cfg.schedule_enabled, uncheckedValue: 0, inputValue: 1,
                                },
                                {
                                    xtype: 'combobox', name: 'schedule', fieldLabel: gettext('Schedule'), editable: true, queryMode: 'local',
                                    value: cfg.schedule || '*-*-* 02:30', displayField: 'text', valueField: 'value',
                                    store: {
                                        fields: ['value', 'text'],
                                        data: [
                                            { value: '*-*-* 02:30', text: gettext('daily 02:30') + ' (*-*-* 02:30)' },
                                            { value: '*-*-* 00/6:00', text: gettext('every 6 hours') + ' (*-*-* 00/6:00)' },
                                            { value: 'Sun *-*-* 03:00', text: gettext('weekly, Sunday 03:00') + ' (Sun *-*-* 03:00)' },
                                            { value: 'hourly', text: gettext('hourly') + ' (hourly)' },
                                        ],
                                    },
                                },
                                { xtype: 'component', html: '<div style="color: #888; margin: 0 0 10px 165px;">' + gettext('systemd calendar syntax, missed runs are caught up after boot.') + '</div>' },
                                {
                                    xtype: 'proxmoxKVComboBox', name: 'notify', fieldLabel: gettext('Notification'),
                                    value: cfg.notify || 'failure', deleteEmpty: false,
                                    comboItems: [
                                        ['failure', gettext('on failure or warning')],
                                        ['always', gettext('always')],
                                        ['never', gettext('never')],
                                    ],
                                },
                                { xtype: 'component', html: '<div style="color: #888; margin: 0 0 10px 165px;">' + gettext('Sent via Datacenter -> Notifications (matcher field type = homelab-host-backup).') + '</div>' },
                                { xtype: 'component', html: '<div style="color: #888; margin-bottom: 6px;">' + gettext('Retention (prune after each backup). Leave empty to manage retention with a prune job on the PBS.') + '</div>' },
                                keepField('last', gettext('Keep last')),
                                keepField('daily', gettext('Keep daily')),
                                keepField('weekly', gettext('Keep weekly')),
                                keepField('monthly', gettext('Keep monthly')),
                                keepField('yearly', gettext('Keep yearly')),
                            ],
                        },
                    ],
                },
            ], gettext('Save'), function(values, w) {
                var paths = [].concat(values.suggested || []);
                (values.extra_paths || '').split(/[\s,;]+/).forEach(function(p) { if (p) { paths.push(p); } });
                delete values.suggested;
                delete values.extra_paths;
                if (!paths.length) {
                    Ext.Msg.alert(gettext('Error'), gettext('Select at least one path.'));
                    return;
                }
                values.paths = paths.join('\n');
                values.encrypt = values.encrypt ? 1 : 0;
                values.schedule_enabled = values.schedule_enabled ? 1 : 0;
                PVE.homelab.request({
                    url: me.api('host-backup-config'),
                    params: values,
                    win: w,
                    success: function(data) {
                        me.setStatus(PVE.homelab.resultHtml(true, data.message));
                        me.loadStatus();
                    },
                });
            });
            return win;
        },

        // ---- Actions ----

        onRun: function() {
            var me = this;
            Ext.Msg.confirm(gettext('Host Backup'), gettext('Start a host backup now?'), function(btn) {
                if (btn !== 'yes') { return; }
                PVE.homelab.request({
                    url: me.api('host-backup-run'),
                    success: function(upid) { PVE.homelab.showTask(upid, function() { me.loadStatus(); }); },
                });
            });
        },

        onTest: function() {
            var me = this;
            me.setStatus('<i class="fa fa-spinner fa-spin"></i> ' + gettext('Connecting...'));
            Proxmox.Utils.API2Request({
                url: me.api('host-backup-test'),
                method: 'POST',
                timeout: 90000,
                success: function(r) { me.setStatus(PVE.homelab.resultHtml(true, r.result.data.message)); },
                failure: function(r) {
                    me.setStatus('');
                    Ext.Msg.alert(gettext('Connection failed'), r.htmlStatus);
                },
            });
        },

        onRestore: function() {
            var me = this;
            var rec = me.getView().getSelection()[0];
            if (!rec) { return; }
            var archives = (rec.data.archives || []).map(function(a) { return [a, a]; });
            if (!archives.length) {
                Ext.Msg.alert(gettext('Info'), gettext('This snapshot contains no file archives.'));
                return;
            }
            PVE.homelab.formWindow(gettext('Restore archive'), 520, [
                {
                    xtype: 'component',
                    html: '<div style="color: #888; margin-bottom: 10px;">' +
                        Ext.String.format(gettext('The archive is restored into a new folder below {0} on this node. Nothing on the running system is overwritten - copy the files you need from there.'), '/var/lib/pve-homelab-tools/host-backup-restore') +
                        '</div>',
                },
                { xtype: 'displayfield', fieldLabel: gettext('Snapshot'), value: Ext.htmlEncode(rec.data.snapshot) },
                { xtype: 'proxmoxKVComboBox', name: 'archive', fieldLabel: gettext('Archive'), comboItems: archives, value: archives[0][0], allowBlank: false },
            ], gettext('Restore'), function(values, w) {
                values.snapshot = rec.data.snapshot;
                PVE.homelab.request({
                    url: me.api('host-backup-restore'),
                    params: values,
                    win: w,
                    success: function(upid) { PVE.homelab.showTask(upid); },
                });
            });
        },

        onExportKey: function() {
            var me = this;
            Proxmox.Utils.API2Request({
                url: me.api('host-backup-key'),
                method: 'GET',
                success: function(r) {
                    var d = r.result.data;
                    Ext.create('Ext.window.Window', {
                        title: gettext('Encryption key'),
                        modal: true,
                        width: 640,
                        bodyPadding: 10,
                        autoShow: true,
                        layout: 'anchor',
                        items: [
                            { xtype: 'component', html: '<div style="margin-bottom: 8px;">' + gettext('Store this key outside this host (password manager, printout). Without it, encrypted backups cannot be restored - e.g. after a reinstall.') + '</div>' },
                            { xtype: 'textareafield', anchor: '100%', height: 140, readOnly: true, value: d.key, fieldStyle: 'font-family: monospace;' },
                            {
                                xtype: 'textareafield', anchor: '100%', height: 200, readOnly: true, hidden: !d.paperkey,
                                value: d.paperkey, fieldLabel: gettext('Paper key'), labelAlign: 'top', fieldStyle: 'font-family: monospace;',
                            },
                        ],
                        buttons: [{ text: gettext('Close'), handler: function(b) { b.up('window').close(); } }],
                    });
                },
                failure: function(r) { Ext.Msg.alert(gettext('Error'), r.htmlStatus); },
            });
        },
    },
});

/*
 * Registration: Add "Host Backup" tab to node view
 */
Ext.define('PVE.homelab.HostBackupTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabHostBackup',
            title: gettext('Host Backup'),
            iconCls: 'fa fa-floppy-o',
            itemId: 'homelab-hostbackup',
        });
    },
});
