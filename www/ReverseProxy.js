/*
 * PVE HomeLab Tools - Reverse Proxy (NPMplus · Hotte)
 *
 * Runs NPMplus · Hotte (https://github.com/Hotte512/NPMplus) in an LXC and
 * manages its proxy hosts through the NPMplus API.
 *
 * - Create a new NPMplus LXC (uses the project's own install/proxmox.sh as PVE task)
 *   or use an existing NPMplus container
 * - Store the NPMplus login (root-only on the host)
 * - List / add / delete proxy hosts, request Let's Encrypt certificates
 *
 * Integrates into: Node → "Reverse Proxy" tab
 * API endpoints:
 *   GET    /nodes/{node}/homelab-tools/proxy-status
 *   POST   /nodes/{node}/homelab-tools/proxy-config
 *   GET    /nodes/{node}/homelab-tools/proxy-routes
 *   GET    /nodes/{node}/homelab-tools/proxy-access-lists
 *   POST   /nodes/{node}/homelab-tools/proxy-route
 *   DELETE /nodes/{node}/homelab-tools/proxy-route
 *   POST   /nodes/{node}/homelab-tools/proxy-create-lxc
 */

Ext.define('PVE.homelab.ReverseProxyPanel', {
    extend: 'Ext.grid.Panel',
    alias: 'widget.pveHomelabReverseProxy',

    title: gettext('Reverse Proxy (NPMplus)'),
    scrollable: true,

    viewConfig: {
        stripeRows: true,
        trackOver: true,
        deferEmptyText: false,
    },
    emptyText: gettext('No proxy hosts.'),

    store: {
        fields: [
            'id', 'domains', 'forward_scheme', 'forward_host', 'forward_port',
            'ssl', 'certificate', 'ssl_forced', 'enabled', 'online', 'access_lists', 'description',
        ],
        sorters: [{ property: 'domains', direction: 'ASC' }],
        data: [],
    },

    columns: [
        {
            text: gettext('Domains'),
            dataIndex: 'domains',
            flex: 2,
            renderer: function(value, meta, record) {
                var icon = record.data.online
                    ? '<i class="fa fa-circle" style="color: #27ae60;"></i> '
                    : '<i class="fa fa-circle" style="color: #e74c3c;"></i> ';
                var desc = record.data.description
                    ? '<br><span style="color: #888;">' + Ext.htmlEncode(record.data.description) + '</span>'
                    : '';
                return icon + Ext.htmlEncode(value) + desc;
            },
        },
        {
            text: gettext('Target'),
            dataIndex: 'forward_host',
            flex: 2,
            renderer: function(value, meta, record) {
                return Ext.htmlEncode(record.data.forward_scheme + '://' + value + ':' + record.data.forward_port);
            },
        },
        {
            text: 'SSL',
            dataIndex: 'ssl',
            width: 160,
            renderer: function(value, meta, record) {
                if (!value) {
                    return '<span style="color: #999;"><i class="fa fa-unlock"></i> ' + gettext('none') + '</span>';
                }
                return '<span style="color: #27ae60;"><i class="fa fa-lock"></i> ' +
                    Ext.htmlEncode(record.data.certificate || gettext('yes')) +
                    (record.data.ssl_forced ? ' (' + gettext('forced') + ')' : '') + '</span>';
            },
        },
        {
            text: gettext('Access List'),
            dataIndex: 'access_lists',
            flex: 1,
            renderer: function(value) {
                return value ? Ext.htmlEncode(value) : '-';
            },
        },
        {
            text: gettext('Enabled'),
            dataIndex: 'enabled',
            width: 80,
            renderer: Proxmox.Utils.format_boolean,
        },
    ],

    tbar: [
        {
            text: gettext('Setup'),
            iconCls: 'fa fa-cogs',
            itemId: 'setupBtn',
            menu: [
                {
                    text: gettext('Create NPMplus LXC'),
                    iconCls: 'fa fa-plus-circle',
                    handler: 'onCreateLXC',
                },
                {
                    text: gettext('Use existing NPMplus LXC'),
                    iconCls: 'fa fa-link',
                    handler: 'onUseExisting',
                },
                {
                    text: gettext('NPMplus Login'),
                    iconCls: 'fa fa-key',
                    handler: 'onLogin',
                },
            ],
        },
        '-',
        {
            text: gettext('Add Host'),
            iconCls: 'fa fa-plus',
            itemId: 'addBtn',
            disabled: true,
            handler: 'onAddHost',
        },
        {
            text: gettext('Proxmox VE Route'),
            iconCls: 'fa fa-server',
            itemId: 'pveRouteBtn',
            disabled: true,
            tooltip: gettext('Proxy host for the web UI of this node, incl. ACME pass-through for its own certificate'),
            handler: 'onPveRoute',
        },
        {
            text: gettext('Delete'),
            iconCls: 'fa fa-trash-o',
            itemId: 'deleteBtn',
            disabled: true,
            handler: 'onDeleteHost',
        },
        '-',
        {
            text: gettext('Open NPMplus'),
            iconCls: 'fa fa-external-link',
            itemId: 'openBtn',
            disabled: true,
            handler: 'onOpenUI',
        },
        {
            text: gettext('Refresh'),
            iconCls: 'fa fa-refresh',
            handler: 'onRefresh',
        },
        '->',
        {
            xtype: 'component',
            itemId: 'statusBar',
            html: '',
            style: 'padding-right: 10px; color: #666;',
        },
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
        selectionchange: function(sm, selections) {
            this.down('#deleteBtn')?.setDisabled(!selections.length || !this.homelabReady);
        },
    },

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            this.loadStatus();
        },

        getNode: function() {
            return PVE.homelab.getNode(this.getView());
        },

        api: function(path) {
            return '/nodes/' + encodeURIComponent(this.getNode()) + '/homelab-tools/' + path;
        },

        setStatus: function(html) {
            this.getView().down('#statusBar')?.setHtml(html);
        },

        showResult: function(ok, msg) {
            this.setStatus('<span style="color: ' + (ok ? '#27ae60' : '#e74c3c') + ';">' +
                '<i class="fa fa-' + (ok ? 'check' : 'times') + '"></i> ' + Ext.htmlEncode(msg) + '</span>');
        },

        // ---- Status ----

        loadStatus: function() {
            var me = this;
            Proxmox.Utils.API2Request({
                url: me.api('proxy-status'),
                method: 'GET',
                success: function(response) {
                    me.status = response.result.data;
                    me.renderStatus(me.status);
                },
                failure: function(response) {
                    me.showResult(false, response.htmlStatus);
                },
            });
        },

        card: function(label, text, icon, color) {
            return '<div style="flex: 1; min-width: 160px; background: #f8f9fa; border-radius: 8px; padding: 12px;">' +
                '<div style="color: #666; font-size: 0.85em;">' + Ext.htmlEncode(label) + '</div>' +
                '<div style="font-size: 1.1em; font-weight: bold; color: ' + color + ';">' +
                '<i class="fa ' + icon + '"></i> ' + Ext.htmlEncode(text) + '</div></div>';
        },

        renderStatus: function(s) {
            var me = this;
            var view = me.getView();
            var html = [];
            var ready = s.configured && s.running && s.npmplus_running && s.admin_setup && s.credentials_set;
            view.homelabReady = !!ready;

            view.down('#addBtn').setDisabled(!ready);
            view.down('#pveRouteBtn').setDisabled(!ready);
            view.down('#deleteBtn').setDisabled(!ready || !view.getSelection().length);
            view.down('#openBtn').setDisabled(!(s.running && s.ip));

            if (!s.configured) {
                html.push(
                    '<div style="padding: 10px 0;"><i class="fa fa-info-circle" style="color: #3498db;"></i> ',
                    gettext('No NPMplus container configured.') + ' ',
                    gettext('Use "Setup" to create a new NPMplus LXC or to link an existing one.'),
                    '</div>'
                );
            } else {
                html.push('<div style="display: flex; gap: 12px; flex-wrap: wrap;">');
                html.push(me.card('LXC', 'CT ' + s.ctid + ' — ' +
                    (s.running ? gettext('Running') : gettext('Stopped')) + (s.ip ? ' (' + s.ip + ')' : ''),
                    'fa-cube', s.running ? '#27ae60' : '#e74c3c'));
                html.push(me.card('NPMplus', s.npmplus_running
                    ? (s.admin_setup ? gettext('Running') : gettext('Running, admin not set up'))
                    : gettext('Not reachable'),
                    'fa-exchange', s.npmplus_running ? (s.admin_setup ? '#27ae60' : '#e67e22') : '#e74c3c'));
                html.push(me.card(gettext('Plugin login'), s.credentials_set ? gettext('Stored') : gettext('Missing'),
                    'fa-key', s.credentials_set ? '#27ae60' : '#e67e22'));
                if (s.owner_node) {
                    html.push(me.card(gettext('Node'), s.owner_node, 'fa-server', '#3498db'));
                }
                html.push('</div>');

                var hint = '';
                if (s.running && s.npmplus_running && !s.admin_setup) {
                    hint = gettext('Open NPMplus and create the admin account, then enter the login via "Setup → NPMplus Login".');
                } else if (s.npmplus_running && !s.credentials_set) {
                    hint = gettext('Enter an NPMplus login via "Setup → NPMplus Login" (an account without 2FA).');
                } else if (s.running && !s.npmplus_running) {
                    hint = gettext('NPMplus does not answer inside the container. Check with: pct exec ') +
                        s.ctid + ' -- docker ps';
                }
                if (s.error) {
                    // backend could not determine the state (details are also in the pvedaemon journal)
                    html.push('<div style="margin-top: 10px; background: #fdecea; border-left: 4px solid #e74c3c; padding: 8px 12px;">' +
                        '<i class="fa fa-exclamation-circle"></i> ' +
                        Ext.htmlEncode(gettext('Status problem') + ': ' + s.error) + '</div>');
                }
                if (hint) {
                    html.push('<div style="margin-top: 10px; background: #fff8e6; border-left: 4px solid #e67e22; padding: 8px 12px;">' +
                        '<i class="fa fa-exclamation-triangle"></i> ' + Ext.htmlEncode(hint) + '</div>');
                }
            }
            view.down('#statusContent').setHtml(html.join(''));

            if (ready) {
                me.loadRoutes();
            } else {
                view.getStore().removeAll();
            }
        },

        loadRoutes: function() {
            var me = this;
            var view = me.getView();
            Proxmox.Utils.API2Request({
                url: me.api('proxy-routes'),
                method: 'GET',
                success: function(response) {
                    view.getStore().loadData(response.result.data || []);
                },
                failure: function(response) {
                    view.getStore().removeAll();
                    me.showResult(false, response.htmlStatus);
                },
            });
        },

        onRefresh: function() {
            this.setStatus('');
            this.loadStatus();
        },

        onOpenUI: function() {
            var s = this.status || {};
            if (s.ip) {
                window.open('https://' + s.ip + ':' + (s.port || 81) + '/', '_blank', 'noopener');
            }
        },

        // ---- Generic dialog helper ----

        formWindow: function(title, width, items, submitText, onSubmit) {
            var win = Ext.create('Ext.window.Window', {
                title: title,
                modal: true,
                width: width,
                layout: 'fit',
                items: [{
                    xtype: 'form',
                    bodyPadding: 15,
                    defaults: { anchor: '100%', labelWidth: 150 },
                    items: items,
                }],
                buttons: [
                    { text: gettext('Cancel'), handler: function() { win.close(); } },
                    {
                        text: submitText,
                        formBind: true,
                        handler: function() {
                            var form = win.down('form').getForm();
                            if (!form.isValid()) return;
                            var values = form.getValues();
                            Ext.Object.each(Ext.apply({}, values), function(k, v) {
                                if (v === '' || v === null || v === undefined) delete values[k];
                            });
                            onSubmit(values, win);
                        },
                    },
                ],
            });
            win.show();
            return win;
        },

        // ---- Setup: create LXC ----

        onCreateLXC: function() {
            var me = this;
            var node = me.getNode();
            Proxmox.Utils.API2Request({
                url: '/cluster/nextid',
                method: 'GET',
                success: function(r) { me.showCreateDialog(node, r.result.data); },
                failure: function() { me.showCreateDialog(node, ''); },
            });
        },

        showCreateDialog: function(node, nextid) {
            var me = this;
            me.formWindow(gettext('Create NPMplus LXC'), 560, [
                {
                    xtype: 'component',
                    html: '<div style="color: #666; margin-bottom: 10px;">' +
                        gettext('Runs the NPMplus · Hotte Proxmox installer as a task: creates an unprivileged LXC (nesting, keyctl), installs Docker and NPMplus.') +
                        '</div>',
                },
                { xtype: 'proxmoxintegerfield', fieldLabel: 'CT ID', name: 'ctid', minValue: 100, value: nextid, allowBlank: false },
                { xtype: 'textfield', fieldLabel: gettext('Hostname'), name: 'hostname', value: 'npmplus-hotte' },
                {
                    xtype: 'proxmoxKVComboBox', fieldLabel: gettext('OS'), name: 'os', value: 'alpine',
                    comboItems: [['alpine', 'Alpine (small)'], ['debian', 'Debian 12']],
                },
                { xtype: 'pveStorageSelector', fieldLabel: gettext('Storage'), name: 'storage', nodename: node, storageContent: 'rootdir', autoSelect: true },
                { xtype: 'pveStorageSelector', fieldLabel: gettext('Template Storage'), name: 'template-storage', nodename: node, storageContent: 'vztmpl', autoSelect: true },
                { xtype: 'PVE.form.BridgeSelector', fieldLabel: gettext('Bridge'), name: 'bridge', nodename: node, value: 'vmbr0', autoSelect: false },
                { xtype: 'proxmoxintegerfield', fieldLabel: 'VLAN Tag', name: 'vlan', minValue: 1, maxValue: 4094, emptyText: gettext('none') },
                { xtype: 'textfield', fieldLabel: 'IPv4/CIDR', name: 'ip', value: 'dhcp', emptyText: 'dhcp or 192.168.1.20/24', allowBlank: false },
                { xtype: 'textfield', fieldLabel: gettext('Gateway'), name: 'gateway', emptyText: gettext('only for static IP') },
                { xtype: 'textfield', fieldLabel: "Let's Encrypt E-Mail", name: 'acme-email', vtype: 'email' },
                { xtype: 'proxmoxcheckbox', fieldLabel: 'CrowdSec', name: 'crowdsec', uncheckedValue: 0, inputValue: 1 },
                { xtype: 'proxmoxcheckbox', fieldLabel: 'UniFi API Guard', name: 'unifi-guard', uncheckedValue: 0, inputValue: 1 },
                { xtype: 'proxmoxcheckbox', fieldLabel: gettext('Auto update'), name: 'auto-update', checked: true, uncheckedValue: 0, inputValue: 1 },
            ], gettext('Create'), function(values, win) {
                Proxmox.Utils.API2Request({
                    url: me.api('proxy-create-lxc'),
                    method: 'POST',
                    params: values,
                    success: function(response) {
                        win.close();
                        Ext.create('Proxmox.window.TaskViewer', {
                            autoShow: true,
                            upid: response.result.data,
                            listeners: { destroy: function() { me.loadStatus(); } },
                        });
                    },
                    failure: function(response) {
                        Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                    },
                });
            });
        },

        // ---- Setup: existing LXC / login ----

        onUseExisting: function() {
            var me = this;
            var s = me.status || {};
            me.formWindow(gettext('Use existing NPMplus LXC'), 460, [
                { xtype: 'pveGuestIDSelector', fieldLabel: 'CT ID', name: 'ctid', guestType: 'lxc', loadNextFreeID: false, validateExists: true, value: s.ctid || '' },
                { xtype: 'proxmoxintegerfield', fieldLabel: gettext('NPMplus port'), name: 'port', minValue: 1, maxValue: 65535, value: s.port || 81 },
            ], gettext('Save'), function(values, win) {
                me.saveConfig(values, win);
            });
        },

        onLogin: function() {
            var me = this;
            if (!(me.status || {}).configured) {
                Ext.Msg.alert(gettext('Info'), gettext('Configure the NPMplus container first.'));
                return;
            }
            me.formWindow(gettext('NPMplus Login'), 460, [
                {
                    xtype: 'component',
                    html: '<div style="color: #666; margin-bottom: 10px;">' +
                        gettext('Stored root-only in /etc/pve/priv on the host. Accounts with 2FA (TOTP) cannot be used; create a separate NPMplus user for the plugin if needed.') +
                        '</div>',
                },
                { xtype: 'textfield', fieldLabel: gettext('E-Mail'), name: 'email', vtype: 'email', allowBlank: false },
                { xtype: 'textfield', fieldLabel: gettext('Password'), name: 'password', inputType: 'password', allowBlank: false },
            ], gettext('Verify & Save'), function(values, win) {
                me.saveConfig(values, win);
            });
        },

        saveConfig: function(values, win) {
            var me = this;
            win.mask(gettext('Please wait...'));
            Proxmox.Utils.API2Request({
                url: me.api('proxy-config'),
                method: 'POST',
                params: values,
                success: function(response) {
                    win.close();
                    me.showResult(true, response.result.data.message);
                    me.loadStatus();
                },
                failure: function(response) {
                    win.unmask();
                    Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                },
            });
        },

        // ---- Hosts ----

        onAddHost: function() {
            var me = this;
            var accessStore = Ext.create('Ext.data.Store', {
                fields: ['id', 'name'],
                data: [{ id: '', name: gettext('none') }],
            });
            Proxmox.Utils.API2Request({
                url: me.api('proxy-access-lists'),
                method: 'GET',
                success: function(r) {
                    accessStore.add(r.result.data || []);
                },
            });

            me.formWindow(gettext('Add Proxy Host'), 520, [
                { xtype: 'textfield', fieldLabel: gettext('Domains'), name: 'domains', allowBlank: false, emptyText: 'app.example.com, www.example.com' },
                {
                    xtype: 'proxmoxKVComboBox', fieldLabel: gettext('Scheme'), name: 'forward_scheme', value: 'http',
                    comboItems: [['http', 'http'], ['https', 'https']],
                },
                { xtype: 'textfield', fieldLabel: gettext('Target host/IP'), name: 'forward_host', allowBlank: false, emptyText: '192.168.1.100' },
                { xtype: 'proxmoxintegerfield', fieldLabel: gettext('Target port'), name: 'forward_port', minValue: 1, maxValue: 65535, allowBlank: false, value: 80 },
                { xtype: 'proxmoxcheckbox', fieldLabel: "Let's Encrypt", name: 'ssl', checked: true, uncheckedValue: 0, inputValue: 1,
                    boxLabel: gettext('request certificate (HTTP challenge, port 80 must be reachable)') },
                { xtype: 'proxmoxcheckbox', fieldLabel: gettext('Force SSL'), name: 'ssl_forced', checked: true, uncheckedValue: 0, inputValue: 1 },
                {
                    xtype: 'combobox', fieldLabel: gettext('Access List'), name: 'access_list_id',
                    store: accessStore, valueField: 'id', displayField: 'name', queryMode: 'local',
                    editable: false, value: '',
                },
                { xtype: 'textfield', fieldLabel: gettext('Description'), name: 'description' },
            ], gettext('Add'), function(values, win) {
                win.mask(gettext('Creating host (certificate request can take a minute)...'));
                Proxmox.Utils.API2Request({
                    url: me.api('proxy-route'),
                    method: 'POST',
                    params: values,
                    timeout: 180000,
                    success: function(response) {
                        win.close();
                        me.showResult(true, response.result.data.message);
                        me.loadRoutes();
                    },
                    failure: function(response) {
                        win.unmask();
                        Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                    },
                });
            });
        },

        // ---- Route to the PVE web UI of this node + ACME certificate ----

        onPveRoute: function() {
            var me = this;
            var node = me.getNode();

            var win; // set below; the store callbacks run later
            var ipStore = Ext.create('Ext.data.Store', { fields: ['ip', 'label'] });
            Proxmox.Utils.API2Request({
                url: '/nodes/' + encodeURIComponent(node) + '/network',
                method: 'GET',
                success: function(r) {
                    (r.result.data || []).forEach(function(i) {
                        if (i.address && i.active !== 0) {
                            ipStore.add({ ip: i.address, label: i.address + ' (' + i.iface + ')' });
                        }
                    });
                    var f = win && win.down('[name=target]');
                    if (f && !f.getValue() && ipStore.getCount()) f.setValue(ipStore.getAt(0).get('ip'));
                },
            });

            var accessStore = Ext.create('Ext.data.Store', {
                fields: ['id', 'name'],
                data: [{ id: '', name: gettext('none') }],
            });
            Proxmox.Utils.API2Request({
                url: me.api('proxy-access-lists'),
                method: 'GET',
                success: function(r) { accessStore.add(r.result.data || []); },
            });

            var acctStore = Ext.create('Ext.data.Store', { fields: ['name'] });
            Proxmox.Utils.API2Request({
                url: '/cluster/acme/account',
                method: 'GET',
                success: function(r) {
                    acctStore.loadData(r.result.data || []);
                    var f = win && win.down('[name=acme_account]');
                    if (f && !f.getValue() && acctStore.getCount()) f.setValue(acctStore.getAt(0).get('name'));
                },
            });

            win = me.formWindow(Ext.String.format(gettext('Proxmox VE route for node {0}'), node), 560, [
                {
                    xtype: 'component', margin: '0 0 10 0',
                    html: gettext('Creates an NPMplus proxy host for the web UI of this node (port 8006). ACME challenges that NPMplus does not answer itself are passed to port 80 of the node, so the node can get its own Let\'s Encrypt certificate.'),
                },
                { xtype: 'textfield', fieldLabel: gettext('Domain'), name: 'domain', allowBlank: false, emptyText: 'pve.example.com' },
                {
                    xtype: 'combobox', fieldLabel: gettext('Node IP'), name: 'target', store: ipStore,
                    valueField: 'ip', displayField: 'label', queryMode: 'local', editable: true, allowBlank: false,
                    regex: /^\d{1,3}(\.\d{1,3}){3}$/, regexText: gettext('IPv4 address'),
                    emptyText: gettext('IP of this node as seen from NPMplus'),
                },
                { xtype: 'proxmoxcheckbox', fieldLabel: "Let's Encrypt (NPMplus)", name: 'ssl', checked: true, uncheckedValue: 0, inputValue: 1,
                    boxLabel: gettext('certificate for the proxy (DNS must point to NPMplus)') },
                {
                    xtype: 'combobox', fieldLabel: gettext('Access List'), name: 'access_list_id',
                    store: accessStore, valueField: 'id', displayField: 'name', queryMode: 'local',
                    editable: false, value: '',
                },
                { xtype: 'proxmoxcheckbox', fieldLabel: gettext('Node certificate'), name: 'acme_order', checked: true, uncheckedValue: 0, inputValue: 1,
                    boxLabel: gettext('set domain on this node and order the certificate via ACME (standalone, port 80)') },
                {
                    xtype: 'combobox', fieldLabel: gettext('ACME account'), name: 'acme_account', store: acctStore,
                    valueField: 'name', displayField: 'name', queryMode: 'local', editable: false,
                    emptyText: gettext('Datacenter -> ACME: register an account first'),
                },
            ], gettext('Create'), function(values, w) {
                var acme = values.acme_order == 1;
                if (acme && !values.acme_account) {
                    Ext.Msg.alert(gettext('Error'), gettext('No ACME account. Register one under Datacenter -> ACME, or uncheck "Node certificate".'));
                    return;
                }
                var params = { domain: values.domain, target: values.target, 'target-node': node, ssl: values.ssl };
                if (values.access_list_id) params.access_list_id = values.access_list_id;
                w.mask(gettext('Creating host (certificate request can take a minute)...'));
                Proxmox.Utils.API2Request({
                    url: me.api('proxy-pve-route'),
                    method: 'POST',
                    params: params,
                    timeout: 180000,
                    success: function(response) {
                        me.showResult(true, response.result.data.message);
                        me.loadRoutes();
                        if (!acme) { w.close(); return; }
                        me.orderNodeCertificate(node, values.domain, values.acme_account, w);
                    },
                    failure: function(response) {
                        w.unmask();
                        Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                    },
                });
            });
        },

        // Native PVE API, same as Node -> Certificates -> ACME: add the domain to the
        // standalone (http-01) domain list of the node, set the account, then order.
        orderNodeCertificate: function(node, domain, account, w) {
            var base = '/nodes/' + encodeURIComponent(node);
            var fail = function(response) {
                w.unmask();
                Ext.Msg.alert(gettext('Error'), gettext('Proxy host was created, but the node certificate failed:') + '<br>' + response.htmlStatus);
            };
            w.mask(gettext('Configuring ACME on the node...'));
            Proxmox.Utils.API2Request({
                url: base + '/config',
                method: 'GET',
                failure: fail,
                success: function(r) {
                    var cfg = r.result.data || {};
                    var acme = PVE.Parser.parseACME(cfg.acme);
                    if (!acme) {
                        fail({ htmlStatus: gettext('Cannot parse the ACME setting of this node.') });
                        return;
                    }
                    acme.account = account;
                    PVE.Utils.add_domain_to_acme(acme, domain);
                    Proxmox.Utils.API2Request({
                        url: base + '/config',
                        method: 'PUT',
                        params: { acme: PVE.Parser.printACME(acme), digest: cfg.digest },
                        failure: fail,
                        success: function() {
                            Proxmox.Utils.API2Request({
                                url: base + '/certificates/acme/certificate',
                                method: 'POST',
                                params: { force: 1 },
                                failure: fail,
                                success: function(resp) {
                                    w.close();
                                    Ext.create('Proxmox.window.TaskViewer', { upid: resp.result.data }).show();
                                },
                            });
                        },
                    });
                },
            });
        },

        onDeleteHost: function() {
            var me = this;
            var rec = me.getView().getSelection()[0];
            if (!rec) return;
            Ext.Msg.confirm(
                gettext('Delete Proxy Host'),
                Ext.String.format(gettext('Delete proxy host "{0}" in NPMplus?'), Ext.htmlEncode(rec.data.domains)),
                function(btn) {
                    if (btn !== 'yes') return;
                    Proxmox.Utils.API2Request({
                        url: me.api('proxy-route'),
                        method: 'DELETE',
                        params: { id: rec.data.id },
                        success: function(response) {
                            me.showResult(true, response.result.data.message);
                            me.loadRoutes();
                        },
                        failure: function(response) {
                            Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                        },
                    });
                }
            );
        },
    },
});

/*
 * Registration: Add "Reverse Proxy" tab to node view
 */
Ext.define('PVE.homelab.ReverseProxyTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabReverseProxy',
            title: gettext('Reverse Proxy'),
            iconCls: 'fa fa-exchange',
            itemId: 'homelab-proxy',
        });
    },
});
