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
 *   GET    /nodes/{node}/homelab-tools/proxy-network   (bridges for the network choice of the setup dialog)
 *   POST   /nodes/{node}/homelab-tools/proxy-forward   (one-click forward of tcp 80/443 to the CT)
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
            'ssl', 'certificate', 'ssl_forced', 'enabled', 'online', 'access_lists', 'access_list_id', 'description',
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
                if (value) {
                    return '<i class="fa fa-shield" style="color: #27ae60;"></i> ' + Ext.htmlEncode(value);
                }
                return '<span style="color: #e67e22;"><i class="fa fa-unlock-alt"></i> ' + gettext('unprotected') + '</span>';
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
                    // the installer from GitHub runs as root on the host (disabled state: see init)
                    itemId: 'createLxcItem',
                    disabled: true,
                    tooltip: gettext('Only root@pam (the installer runs as root on the host).'),
                },
                {
                    text: gettext('Use existing NPMplus LXC'),
                    iconCls: 'fa fa-link',
                    handler: 'onUseExisting',
                    // the stored login is sent into that container (disabled state: see init)
                    itemId: 'useExistingItem',
                    disabled: true,
                    tooltip: gettext('Only root@pam (the stored login is sent into that container).'),
                },
                {
                    text: gettext('Remove own NPMplus of this node'),
                    iconCls: 'fa fa-chain-broken',
                    handler: 'onRemoveNodeInstance',
                    // only root@pam, only if this node has its own (see init / renderStatus)
                    itemId: 'removeNodeItem',
                    disabled: true,
                    tooltip: gettext('The node then uses the cluster-wide NPMplus again. The container is not deleted.'),
                },
                {
                    text: gettext('NPMplus Login'),
                    iconCls: 'fa fa-key',
                    handler: 'onLogin',
                },
                {
                    text: gettext('Access protection'),
                    iconCls: 'fa fa-shield',
                    itemId: 'protectionItem',
                    disabled: true,
                    handler: 'onAccessProtection',
                },
                {
                    text: gettext('Forward admin UI (port 81)'),
                    iconCls: 'fa fa-random',
                    itemId: 'adminFwdItem',
                    disabled: true,
                    tooltip: gettext('Make the NPMplus admin UI reachable from outside (only with a strong password and 2FA)'),
                    handler: 'onForwardAdmin',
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
            text: gettext('Port forward 80/443'),
            iconCls: 'fa fa-random',
            itemId: 'forwardBtn',
            disabled: true,
            tooltip: gettext('Forward tcp 80 and 443 of this node (default-route interface) to the NPMplus container'),
            handler: 'onForward',
        },
        {
            text: gettext('Access'),
            iconCls: 'fa fa-shield',
            itemId: 'accessBtn',
            disabled: true,
            tooltip: gettext('Set or remove the access list of the selected proxy host'),
            handler: 'onRouteAccess',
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
            style: 'padding-right: 10px; color: #888;',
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
            this.down('#accessBtn')?.setDisabled(!selections.length || !this.homelabReady);
        },
    },

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            // set here, not in the class body: that is evaluated once at script load, before the login
            var notRoot = Proxmox.UserName !== 'root@pam';
            var menu = view.down('#setupBtn').getMenu();
            menu.down('#createLxcItem').setDisabled(notRoot);
            menu.down('#useExistingItem').setDisabled(notRoot);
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
                    me.showResult(false, PVE.homelab.errText(response));
                },
            });
        },

        card: function(label, text, icon, color) {
            return '<div style="flex: 1; min-width: 160px; background: rgba(128,128,128,0.10); border-radius: 8px; padding: 12px;">' +
                '<div style="color: #888; font-size: 0.85em;">' + Ext.htmlEncode(label) + '</div>' +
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
            view.down('#accessBtn').setDisabled(!ready || !view.getSelection().length);
            view.down('#setupBtn').getMenu().down('#protectionItem').setDisabled(!ready);
            view.down('#openBtn').setDisabled(!(s.running && s.ip));
            view.down('#forwardBtn').setDisabled(!(s.running && s.ip));
            view.down('#setupBtn').getMenu().down('#adminFwdItem').setDisabled(!(s.running && s.ip && (s.forward || {}).iface));
            view.down('#setupBtn').getMenu().down('#removeNodeItem').setDisabled(Proxmox.UserName !== 'root@pam' || s.scope !== 'node');

            if (!s.configured) {
                html.push(
                    '<div style="padding: 10px 0;"><i class="fa fa-info-circle" style="color: #3498db;"></i> ',
                    gettext('No NPMplus container configured.') + ' ',
                    gettext('Use "Setup" to create a new NPMplus LXC or to link an existing one.'),
                    '</div>'
                );
                html.push(me.instancesHint(s));
            } else {
                html.push('<div style="display: flex; gap: 12px; flex-wrap: wrap;">');
                var addrs = [];
                if (s.private_ip) addrs.push(gettext('private') + ' ' + s.private_ip);
                if (s.lan_ip) addrs.push('LAN ' + s.lan_ip);
                html.push(me.card('LXC', 'CT ' + s.ctid + ' — ' +
                    (s.running ? gettext('Running') : gettext('Stopped')) + (addrs.length ? ' (' + addrs.join(', ') + ')' : ''),
                    'fa-cube', s.running ? '#27ae60' : '#e74c3c'));
                html.push(me.card('NPMplus', s.npmplus_running
                    ? (s.admin_setup ? gettext('Running') : gettext('Running, admin not set up'))
                    : gettext('Not reachable'),
                    'fa-exchange', s.npmplus_running ? (s.admin_setup ? '#27ae60' : '#e67e22') : '#e74c3c'));
                html.push(me.card(gettext('Plugin login'), s.credentials_set ? gettext('Stored') : gettext('Missing'),
                    'fa-key', s.credentials_set ? '#27ae60' : '#e67e22'));
                if (s.running && s.forward) {
                    var fw = s.forward;
                    if (fw.state === 'active') {
                        html.push(me.card(gettext('Port forward 80/443'),
                            gettext('active') + ' → ' + fw.to_ip, 'fa-random', '#27ae60'));
                    } else if (fw.state === 'conflict') {
                        html.push(me.card(gettext('Port forward 80/443'),
                            gettext('points elsewhere') + ' (' + fw.conflicts.map(function(c) {
                                return c.dport + ' → ' + c.to_ip;
                            }).join(', ') + ')', 'fa-random', '#e67e22'));
                    } else if (fw.state === 'missing') {
                        html.push(me.card(gettext('Port forward 80/443'), gettext('missing'), 'fa-random', '#e67e22'));
                    } else {
                        html.push(me.card(gettext('Port forward 80/443'), gettext('unavailable'), 'fa-random', '#999'));
                    }
                    if ((fw.external || []).length) {
                        html.push(me.card(gettext('External forward 80/443'),
                            gettext('outside the plugin') + ' (' + fw.external.length + ')', 'fa-exclamation-triangle', '#e67e22'));
                    }
                }
                if (s.owner_node) {
                    html.push(me.card(gettext('Node'), s.owner_node, 'fa-server', '#3498db'));
                }
                html.push(me.card(gettext('Used for'), s.scope === 'node'
                    ? Ext.String.format(gettext('this node only ({0})'), s.scope_node)
                    : gettext('cluster-wide (all nodes without their own)'), 'fa-sitemap', '#3498db'));
                html.push('</div>');
                html.push(me.instancesHint(s));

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
                    html.push('<div style="margin-top: 10px; background: rgba(231,76,60,0.14); border-left: 4px solid #e74c3c; padding: 8px 12px;">' +
                        '<i class="fa fa-exclamation-circle"></i> ' +
                        Ext.htmlEncode(gettext('Status problem') + ': ' + s.error) + '</div>');
                }
                if (hint) {
                    html.push('<div style="margin-top: 10px; background: rgba(230,126,34,0.14); border-left: 4px solid #e67e22; padding: 8px 12px;">' +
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
                    me.showResult(false, PVE.homelab.errText(response));
                },
            });
        },

        onRefresh: function() {
            this.setStatus('');
            this.loadStatus();
        },

        onOpenUI: function() {
            var s = this.status || {};
            var port = s.port || 81;
            if (s.lan_ip) {
                window.open('https://' + s.lan_ip + ':' + port + '/', '_blank', 'noopener');
            } else if (s.private_ip) {
                // private-only container: not reachable from the browser directly (port 81 is never forwarded)
                Ext.Msg.show({
                    title: gettext('NPMplus admin UI'),
                    icon: Ext.Msg.INFO,
                    buttons: Ext.Msg.OK,
                    msg: Ext.htmlEncode(Ext.String.format(
                        gettext('The container is only reachable on the private network ({0}). The admin UI (port {1}) is not forwarded by default (Setup -> Forward admin UI). Safest way: an SSH tunnel, then browse to https://localhost:8081/ :'),
                        s.private_ip, port)) +
                        '<pre style="margin-top: 8px;">ssh -L 8081:' + Ext.htmlEncode(s.private_ip) + ':' + Ext.htmlEncode(String(port)) +
                        ' root@&lt;' + Ext.htmlEncode(gettext('host')) + '&gt;</pre>',
                });
            } else if (s.ip) {
                window.open('https://' + s.ip + ':' + port + '/', '_blank', 'noopener');
            }
        },

        // ---- One-click forward of 80/443 to NPMplus ----

        onForward: function() {
            var me = this;
            var s = me.status || {};
            var fw = s.forward || {};
            if (fw.state === 'unavailable' || !fw.iface || !fw.to_ip) {
                Ext.Msg.alert(gettext('Error'), Ext.htmlEncode(fw.reason || gettext('Forward target unknown.')));
                return;
            }
            if (fw.state === 'active') {
                Ext.Msg.alert(gettext('Info'), Ext.htmlEncode(Ext.String.format(
                    gettext('tcp 80/443 on {0} already forward to {1}. To allow HTTPS only from certain addresses, use Port Forwarding -> Allowed sources on the 443 forward.'), fw.iface, fw.to_ip)));
                return;
            }
            me.formWindow(gettext('Port forward 80/443'), 620, [
                {
                    xtype: 'component', margin: '0 0 10 0',
                    html: Ext.htmlEncode(Ext.String.format(
                        gettext('Forward tcp 80 and 443 on {0} to NPMplus ({1}). Optionally allow HTTPS (443) only from certain addresses, e.g. if the proxy hosts are only for you. Port 80 stays open for everybody: Let\'s Encrypt needs it for certificates, and it only redirects to HTTPS.'),
                        fw.iface, fw.to_ip)),
                },
                PVE.homelab.addressField({
                    name: 'sources', fieldLabel: gettext('443 only from'), ipv4Only: true,
                    emptyText: gettext('empty = from everywhere') + '\n203.0.113.10',
                }),
            ], gettext('Preview'), function(values, w) {
                w.close();
                me.forwardPreview(s, fw, values.sources || '');
            });
        },

        forwardPreview: function(s, fw, sources) {
            var me = this;
            var conflict = fw.state === 'conflict';
            var replaced = (fw.conflicts || []).map(function(c) {
                return c.proto + '/' + c.dport + ' → ' + c.to_ip + (c.to_port ? ':' + c.to_port : '');
            });

            // dry run: same preview + automatic rollback as for any forward on the uplink
            Proxmox.Utils.API2Request({
                url: me.api('proxy-forward'),
                method: 'POST',
                params: { preview: 1, replace: conflict ? 1 : 0, sources: sources },
                failure: function(r) { Ext.Msg.alert(gettext('Error'), r.htmlStatus); },
                success: function(r) {
                    var d = r.result.data || {};
                    var warning = gettext('Ports 80/443 become reachable from every network this interface is reachable from. The admin UI (port 81) is not forwarded. After applying you have 60 seconds to confirm; otherwise the change is reverted automatically.');
                    if (replaced.length) {
                        warning = Ext.String.format(gettext('These existing forwards will be REPLACED: {0}.'), replaced.join(', ')) + ' ' + warning;
                    }
                    var external = d.external || [];
                    if (external.length) {
                        warning = Ext.String.format(gettext('Port 80/443 is already forwarded by a rule outside this plugin: {0}. That rule is not changed; only one of the rules takes effect and which one is not predictable. Better remove it first (e.g. the post-up line in /etc/network/interfaces).'), external.join('; ')) + ' ' + warning;
                    }
                    PVE.homelab.previewWindow({
                        title: gettext('Port forward 80/443'),
                        intro: Ext.String.format(
                            gettext('Forward tcp 80 and 443 on {0} (default route of this node) to {1} (NPMplus, CT {2}) and enable hairpin NAT. These nftables rules will be added:'),
                            fw.iface, fw.to_ip, s.ctid),
                        lines: d.rules || [],
                        warning: warning,
                        warnLevel: replaced.length || external.length ? 'warn' : 'info',
                        forceLabel: external.length ? gettext('Forward anyway (the external rule stays)') : undefined,
                        onApply: function(pwin) {
                            var params = { rollback: 60, replace: conflict ? 1 : 0, sources: sources };
                            if (external.length) {
                                params.ignore_external = 1;
                            }
                            PVE.homelab.request({
                                url: me.api('proxy-forward'),
                                params: params,
                                win: pwin,
                                success: function(data) {
                                    me.showResult(true, data.message);
                                    me.loadStatus();
                                    PVE.homelab.safeConfirm(data.rollback, {
                                        title: gettext('Keep the port forward?'),
                                        text: data.message,
                                        onDone: function(result) {
                                            if (result !== 'kept') {
                                                me.showResult(false, gettext('Port forward reverted.'));
                                            }
                                            me.loadStatus();
                                        },
                                    });
                                },
                            });
                        },
                    });
                },
            });
        },

        // ---- Optional forward of the admin UI (port 81) ----
        // A plain nat-forward (Port Forwarding module) on the uplink of the CT's node: preview,
        // then 60 s rollback. Nothing restricts the source address, hence the explicit warning.
        onForwardAdmin: function() {
            var me = this;
            var s = me.status || {};
            var fw = s.forward || {};
            var port = s.port || 81;
            if (!fw.iface || !s.ip) {
                Ext.Msg.alert(gettext('Error'), Ext.htmlEncode(fw.reason || gettext('Forward target unknown.')));
                return;
            }
            var nodeApi = '/nodes/' + encodeURIComponent(s.owner_node || me.getNode()) + '/homelab-tools/';
            // an existing forward to the admin port (also one made by hand in Port Forwarding)?
            Proxmox.Utils.API2Request({
                url: nodeApi + 'nat-status',
                method: 'GET',
                failure: function(r) { Ext.Msg.alert(gettext('Error'), r.htmlStatus); },
                success: function(r) {
                    var have = ((r.result.data || {}).forwards || []).filter(function(f) {
                        return f.to_ip === s.ip && String(f.to_port || f.dport) === String(port) &&
                            f.proto !== 'udp' && f.enabled !== 0;
                    });
                    if (have.length) {
                        Ext.Msg.alert(gettext('Info'), Ext.htmlEncode(Ext.String.format(
                            gettext('The admin UI is already forwarded: {0}. Remove it in the Port Forwarding tab when you no longer need it.'),
                            have.map(function(f) { return f.iface + ' tcp/' + f.dport; }).join(', '))));
                        return;
                    }
                    me.forwardAdminDialog(s, fw, port, nodeApi + 'nat-forward');
                },
            });
        },

        forwardAdminDialog: function(s, fw, port, natApi) {
            var me = this;
            me.formWindow(gettext('Forward the NPMplus admin UI'), 640, [
                {
                    xtype: 'component', margin: '0 0 10 0',
                    html: '<div style="background: rgba(231,76,60,0.14); border-left: 4px solid #c0392b; padding: 8px 12px;">' +
                        '<i class="fa fa-exclamation-triangle"></i> <b>' + gettext('The admin UI controls all proxy hosts and certificates.') + '</b> ' +
                        gettext('Without "Only from" the login page is reachable from everywhere this interface is reachable from (the host firewall does not apply to forwarded traffic). Restrict it to your fixed addresses if you can. Only do this with a long unique password and two-factor authentication (NPMplus: Users -> 2FA). Remove the forward when you no longer need it (Port Forwarding tab).') +
                        '<br><br>' + gettext('Safer alternatives: an SSH tunnel, or a proxy host for the admin UI (target https://127.0.0.1:81) with the access list "IP or password".') +
                        '</div>',
                },
                {
                    xtype: 'displayfield', fieldLabel: gettext('Target'),
                    value: Ext.htmlEncode(s.ip + ':' + port + ' (CT ' + s.ctid + ')'),
                },
                {
                    xtype: 'displayfield', fieldLabel: gettext('Incoming interface'), value: Ext.htmlEncode(fw.iface),
                },
                {
                    xtype: 'proxmoxintegerfield', fieldLabel: gettext('Public port'), name: 'dport', value: port,
                    minValue: 1, maxValue: 65535, allowBlank: false,
                    validator: function(v) {
                        return ['80', '443'].indexOf(String(v)) < 0 || gettext('Ports 80/443 are used for the proxy hosts.');
                    },
                },
                PVE.homelab.addressField({
                    name: 'sources', fieldLabel: gettext('Only from'), ipv4Only: true,
                    emptyText: gettext('empty = from everywhere') + '\n203.0.113.10',
                }),
                {
                    xtype: 'checkbox', name: 'understood', boxLabel: gettext('I have set a strong password and 2FA in NPMplus'),
                },
            ], gettext('Preview'), function(values, w) {
                if (!values.understood) {
                    Ext.Msg.alert(gettext('Error'), gettext('Please set a strong password and 2FA in NPMplus first and confirm it.'));
                    return;
                }
                var params = {
                    iface: fw.iface, proto: 'tcp', dport: String(values.dport), to_ip: s.ip, to_port: port,
                    comment: 'NPMplus admin (CT ' + s.ctid + ')',
                    sources: values.sources || '',
                };
                w.mask(gettext('Please wait...'));
                Proxmox.Utils.API2Request({
                    url: natApi,
                    method: 'POST',
                    params: Ext.apply({ preview: 1 }, params),
                    failure: function(r) { w.unmask(); Ext.Msg.alert(gettext('Error'), r.htmlStatus); },
                    success: function(r) {
                        var d = r.result.data || {};
                        var critical = d.critical || [];
                        var external = d.external || [];
                        if (critical.length) {
                            w.unmask();
                            Ext.Msg.alert(gettext('Error'), Ext.htmlEncode(Ext.String.format(
                                gettext('Port {0} is a management port of this host. Choose another public port.'), values.dport)));
                            return;
                        }
                        w.close();
                        var warning = gettext('After applying you have 60 seconds to confirm; otherwise the forward is removed automatically.');
                        if (external.length) {
                            warning = Ext.String.format(gettext('The port is already forwarded by a rule outside this plugin: {0}. Only one of the rules takes effect.'), external.join('; ')) + ' ' + warning;
                        }
                        PVE.homelab.previewWindow({
                            title: gettext('Forward the NPMplus admin UI'),
                            intro: Ext.String.format(gettext('Forward tcp {0} on {1} to {2}:{3}. These nftables rules will be added:'),
                                values.dport, fw.iface, s.ip, port),
                            lines: d.rules || [],
                            warning: warning,
                            warnLevel: 'warn',
                            forceLabel: external.length ? gettext('Add the forward anyway (the external rule stays)') : undefined,
                            onApply: function(pwin) {
                                var p = Ext.apply({ rollback: d.uplink ? 60 : 0 }, params);
                                if (external.length) p.ignore_external = 1;
                                PVE.homelab.request({
                                    url: natApi,
                                    params: p,
                                    win: pwin,
                                    success: function(data) {
                                        me.showResult(true, data.message);
                                        if (!data.rollback) return;
                                        PVE.homelab.safeConfirm(data.rollback, {
                                            title: gettext('Keep the port forward?'),
                                            text: data.message,
                                            onDone: function(result) {
                                                if (result !== 'kept') me.showResult(false, gettext('Port forward reverted.'));
                                            },
                                        });
                                    },
                                });
                            },
                        });
                    },
                });
            });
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

        // Other NPMplus instances in the cluster (only shown if there is more than the one serving this node).
        instancesHint: function(s) {
            var list = (s.instances || []).filter(function(i) {
                return !(s.configured && i.ctid === s.ctid && (i.scope === s.scope) && (i.scope === 'cluster' || i.node === s.scope_node));
            });
            if (!list.length) return '';
            return '<div style="margin-top: 10px; color: #888;"><i class="fa fa-info-circle"></i> ' +
                Ext.htmlEncode(gettext('Other NPMplus in this cluster') + ': ' + list.map(function(i) {
                    return (i.scope === 'node' ? Ext.String.format(gettext('node {0}'), i.node) : gettext('cluster-wide')) +
                        ' - CT ' + i.ctid + (i.owner_node ? ' (' + gettext('runs on') + ' ' + i.owner_node + ')' : '');
                }).join('; ')) + '</div>';
        },

        // "Used for" field of the create / use-existing dialogs.
        scopeField: function(def) {
            var me = this;
            return {
                xtype: 'proxmoxKVComboBox', fieldLabel: gettext('Used for'), name: 'scope', value: def,
                editable: false, allowBlank: false,
                comboItems: [
                    ['cluster', gettext('Cluster-wide (all nodes without their own NPMplus)')],
                    ['node', Ext.String.format(gettext('Only this node ({0})'), me.getNode())],
                ],
            };
        },

        // Default for "Used for": the instance that serves this node now; a new one on a node that is
        // served by the cluster-wide NPMplus becomes the node's own (keeps the cluster-wide one).
        defaultScope: function(creating) {
            var s = this.status || {};
            if (s.scope === 'node') return 'node';
            if (!s.cluster_ctid) return 'cluster';
            return creating ? 'node' : 'cluster';
        },

        onRemoveNodeInstance: function() {
            var me = this;
            var s = me.status || {};
            Ext.Msg.confirm(gettext('Remove own NPMplus of this node'),
                Ext.htmlEncode(Ext.String.format(gettext('Node {0} will use the cluster-wide NPMplus again{1}. CT {2} and its proxy hosts stay as they are, only the link and the stored login are removed. Port forwards to it also stay.'),
                    s.scope_node, s.cluster_ctid ? ' (CT ' + s.cluster_ctid + ')' : ' - ' + gettext('there is none configured'), s.ctid)),
                function(btn) {
                    if (btn !== 'yes') return;
                    Proxmox.Utils.API2Request({
                        url: me.api('proxy-config'),
                        method: 'POST',
                        params: { 'remove-node-instance': 1 },
                        success: function(response) {
                            me.showResult(true, response.result.data.message);
                            me.loadStatus();
                            me.loadRoutes();
                        },
                        failure: function(response) {
                            Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                        },
                    });
                });
        },

        onCreateLXC: function() {
            var me = this;
            var node = me.getNode();
            // next free CT ID and the bridges of the node (private/LAN role, masquerade, free IP)
            var nextid = '';
            var netinfo = { bridges: [] };
            var pending = 2;
            var done = function() {
                if (--pending === 0) me.showCreateDialog(node, nextid, netinfo);
            };
            Proxmox.Utils.API2Request({
                url: '/cluster/nextid',
                method: 'GET',
                success: function(r) { nextid = r.result.data; done(); },
                failure: done,
            });
            Proxmox.Utils.API2Request({
                url: me.api('proxy-network'),
                method: 'GET',
                success: function(r) { netinfo = r.result.data || netinfo; done(); },
                failure: done,
            });
        },

        showCreateDialog: function(node, nextid, netinfo) {
            var me = this;
            var bridges = netinfo.bridges || [];
            var byName = {};
            bridges.forEach(function(b) { byName[b.name] = b; });
            var privBridges = bridges.filter(function(b) { return b.private; });

            var privStore = Ext.create('Ext.data.Store', {
                fields: ['name', 'label'],
                data: privBridges.map(function(b) { return { name: b.name, label: b.name + ' (' + b.cidr + ')' }; }),
            });

            var win; // set below, used by the handlers
            var mode = function() {
                var f = win && win.down('[name=network]');
                return f ? f.getValue() : 'private';
            };

            var updateWarn = function() {
                if (!win) return; // fired while the window is still being built
                var warn = [];
                var m = mode();
                if (m !== 'private') {
                    var lb = win.down('[name=bridge]').getValue();
                    var ip = win.down('[name=ip]').getValue();
                    if (byName[lb] && !byName[lb].ports && String(ip).toLowerCase() === 'dhcp') {
                        warn.push(Ext.String.format(
                            gettext('Bridge {0} has no physical port and no DHCP server: "dhcp" makes the installer wait 120 s and fail. Use a static IP.'), lb));
                    }
                }
                if (m !== 'lan' && !privBridges.length) {
                    warn.push(gettext('No private bridge found on this node (a bridge with an IP and without physical ports). Create one with the Network Wizard first.'));
                }
                if (m === 'private') {
                    var b = byName[win.down('[name=private_bridge]').getValue()];
                    if (b && !b.internet) {
                        warn.push(Ext.String.format(
                            gettext('No masquerade rule covers {0}: the installer needs internet access. Create internet access first in "Port Forwarding" (masquerade) or the "Network Wizard".'), b.cidr));
                    }
                }
                var c = win.down('#netWarn');
                c.setHidden(!warn.length);
                c.setHtml('<i class="fa fa-exclamation-triangle"></i> ' +
                    warn.map(function(w) { return Ext.htmlEncode(w); }).join('<br>'));
            };

            var onModeChange = function(m) {
                if (!win) return;
                var lan = m !== 'private', priv = m !== 'lan';
                // disabled fields are neither validated nor submitted
                win.down('#lanSet').setHidden(!lan);
                win.down('#lanSet').query('field').forEach(function(f) { f.setDisabled(!lan); });
                win.down('#privSet').setHidden(!priv);
                win.down('#privSet').query('field').forEach(function(f) { f.setDisabled(!priv); });
                win.down('[name=private_bridge]').validate();
                updateWarn();
            };

            var onPrivBridgeChange = function(field, value) {
                if (!win) return;
                var b = byName[value];
                win.down('[name=private_gateway]').setValue(b ? b.gateway : '');
                win.down('[name=private_ip]').setValue(b && b.suggested_ip ? b.suggested_ip : '');
                field.validate();
                updateWarn();
            };

            win = me.formWindow(gettext('Create NPMplus LXC'), 600, [
                {
                    xtype: 'component',
                    html: '<div style="color: #888; margin-bottom: 10px;">' +
                        gettext('Runs the NPMplus · Hotte Proxmox installer as a task: creates an unprivileged LXC (nesting, keyctl), installs Docker and NPMplus.') +
                        '</div>',
                },
                { xtype: 'proxmoxintegerfield', fieldLabel: 'CT ID', name: 'ctid', minValue: 100, value: nextid, allowBlank: false },
                me.scopeField(me.defaultScope(true)),
                { xtype: 'textfield', fieldLabel: gettext('Hostname'), name: 'hostname', value: 'npmplus-hotte' },
                {
                    xtype: 'proxmoxKVComboBox', fieldLabel: gettext('OS'), name: 'os', value: 'alpine',
                    comboItems: [['alpine', 'Alpine (small)'], ['debian', 'Debian 12']],
                },
                { xtype: 'pveStorageSelector', fieldLabel: gettext('Storage'), name: 'storage', nodename: node, storageContent: 'rootdir', autoSelect: true },
                { xtype: 'pveStorageSelector', fieldLabel: gettext('Template Storage'), name: 'template-storage', nodename: node, storageContent: 'vztmpl', autoSelect: true },
                {
                    xtype: 'proxmoxKVComboBox', fieldLabel: gettext('Network'), name: 'network', value: 'private',
                    editable: false, allowBlank: false,
                    comboItems: [
                        ['private', gettext('Private only (NAT bridge, reached via port forward)')],
                        ['lan', gettext('LAN only')],
                        ['both', gettext('Both (LAN for install + private NIC)')],
                    ],
                    listeners: { change: function(f, v) { onModeChange(v); } },
                },
                {
                    xtype: 'container', itemId: 'privSet', layout: 'anchor',
                    defaults: { anchor: '100%', labelWidth: 150 },
                    items: [
                        {
                            xtype: 'combobox', fieldLabel: gettext('Private bridge'), name: 'private_bridge',
                            store: privStore, valueField: 'name', displayField: 'label', queryMode: 'local',
                            editable: false, allowBlank: false, forceSelection: true,
                            value: netinfo.private_bridge || '',
                            validator: function(v) {
                                var b = byName[v];
                                if (mode() === 'private' && b && !b.internet) {
                                    return gettext('No masquerade rule for this network (installer needs internet).');
                                }
                                return true;
                            },
                            listeners: { change: onPrivBridgeChange },
                        },
                        {
                            xtype: 'textfield', fieldLabel: gettext('Private IPv4/CIDR'), name: 'private_ip', allowBlank: false,
                            regex: /^\d{1,3}(\.\d{1,3}){3}\/\d{1,2}$/, regexText: gettext('e.g. 172.10.10.2/24'),
                            emptyText: '172.10.10.2/24',
                        },
                        { xtype: 'displayfield', fieldLabel: gettext('Gateway'), name: 'private_gateway', submitValue: false },
                    ],
                },
                {
                    xtype: 'container', itemId: 'lanSet', layout: 'anchor', hidden: true, disabled: true,
                    defaults: { anchor: '100%', labelWidth: 150 },
                    items: [
                        {
                            xtype: 'PVE.form.BridgeSelector', fieldLabel: gettext('LAN bridge'), name: 'bridge', nodename: node,
                            value: netinfo.default_bridge || 'vmbr0', autoSelect: false,
                            listeners: { change: function() { updateWarn(); } },
                        },
                        { xtype: 'proxmoxintegerfield', fieldLabel: 'VLAN Tag', name: 'vlan', minValue: 1, maxValue: 4094, emptyText: gettext('none') },
                        {
                            xtype: 'textfield', fieldLabel: 'IPv4/CIDR', name: 'ip', value: 'dhcp', emptyText: 'dhcp or 192.168.1.20/24', allowBlank: false,
                            listeners: { change: function() { updateWarn(); } },
                        },
                        { xtype: 'textfield', fieldLabel: gettext('Gateway'), name: 'gateway', emptyText: gettext('only for static IP') },
                    ],
                },
                {
                    xtype: 'component', itemId: 'netWarn', hidden: true, margin: '0 0 10 0',
                    style: 'background: rgba(230,126,34,0.14); border-left: 4px solid #e67e22; padding: 8px 12px;',
                    html: '',
                },
                { xtype: 'textfield', fieldLabel: "Let's Encrypt E-Mail", name: 'acme-email', vtype: 'email' },
                { xtype: 'proxmoxcheckbox', fieldLabel: 'CrowdSec', name: 'crowdsec', uncheckedValue: 0, inputValue: 1 },
                { xtype: 'proxmoxcheckbox', fieldLabel: 'UniFi API Guard', name: 'unifi-guard', uncheckedValue: 0, inputValue: 1 },
                { xtype: 'proxmoxcheckbox', fieldLabel: gettext('Auto update'), name: 'auto-update', checked: true, uncheckedValue: 0, inputValue: 1 },
            ], gettext('Create'), function(values, w) {
                delete values.private_gateway; // display only (the backend uses the bridge address)
                if (values.network === 'private') {
                    ['bridge', 'vlan', 'ip', 'gateway'].forEach(function(k) { delete values[k]; });
                } else if (values.network === 'lan') {
                    ['private_bridge', 'private_ip'].forEach(function(k) { delete values[k]; });
                }
                Proxmox.Utils.API2Request({
                    url: me.api('proxy-create-lxc'),
                    method: 'POST',
                    params: values,
                    success: function(response) {
                        w.close();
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
            // initial state (default: private only)
            onModeChange('private');
            onPrivBridgeChange(win.down('[name=private_bridge]'), netinfo.private_bridge || '');
        },

        // ---- Setup: existing LXC / login ----

        onUseExisting: function() {
            var me = this;
            var s = me.status || {};
            me.formWindow(gettext('Use existing NPMplus LXC'), 520, [
                { xtype: 'pveGuestIDSelector', fieldLabel: 'CT ID', name: 'ctid', guestType: 'lxc', loadNextFreeID: false, validateExists: true, value: s.ctid || '' },
                me.scopeField(me.defaultScope(false)),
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
                    html: '<div style="color: #888; margin-bottom: 10px;">' +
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
            var win;
            var accessStore = me.accessListStore(function() { return win; });

            win = me.formWindow(gettext('Add Proxy Host'), 520, [
                { xtype: 'textfield', fieldLabel: gettext('Domains'), name: 'domains', allowBlank: false, emptyText: 'app.example.com, www.example.com' },
                {
                    xtype: 'proxmoxKVComboBox', fieldLabel: gettext('Scheme'), name: 'forward_scheme', value: 'http',
                    comboItems: [['http', 'http'], ['https', 'https']],
                },
                me.guestTargetCombo(),
                { xtype: 'textfield', fieldLabel: gettext('Target host/IP'), name: 'forward_host', allowBlank: false, emptyText: '192.168.1.100' },
                { xtype: 'proxmoxintegerfield', fieldLabel: gettext('Target port'), name: 'forward_port', minValue: 1, maxValue: 65535, allowBlank: false, value: 80 },
                { xtype: 'proxmoxcheckbox', fieldLabel: "Let's Encrypt", name: 'ssl', checked: true, uncheckedValue: 0, inputValue: 1,
                    boxLabel: gettext('request certificate (HTTP challenge, port 80 must be reachable)') },
                { xtype: 'proxmoxcheckbox', fieldLabel: gettext('Force SSL'), name: 'ssl_forced', checked: true, uncheckedValue: 0, inputValue: 1 },
                me.accessListCombo(accessStore),
                { xtype: 'textfield', fieldLabel: gettext('Description'), name: 'description' },
            ], gettext('Add'), function(values, w) {
                if (!values.access_list_id) {
                    delete values.access_list_id; // "none" = 0, the API wants no value then
                }
                if (values.access_list_id && !(values.ssl == 1 && values.ssl_forced == 1)) {
                    Ext.Msg.alert(gettext('Error'), gettext('An access list needs "Let\'s Encrypt" and "Force SSL", otherwise the password is sent in clear text.'));
                    return;
                }
                w.mask(gettext('Creating host (certificate request can take a minute)...'));
                Proxmox.Utils.API2Request({
                    url: me.api('proxy-route'),
                    method: 'POST',
                    params: values,
                    timeout: 180000,
                    success: function(response) {
                        w.close();
                        me.showResult(true, response.result.data.message);
                        me.loadRoutes();
                    },
                    failure: function(response) {
                        w.unmask();
                        Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                    },
                });
            });
        },

        // Guest picker for "Add Host": one entry per guest address (guest-ips of the node of the
        // NPMplus CT), addresses on the bridges of the CT first. Fills "Target host/IP"; the field
        // stays editable for other targets.
        guestTargetCombo: function() {
            var me = this;
            var s = me.status || {};
            var node = s.owner_node || me.getNode();
            return {
                xtype: 'combobox', fieldLabel: gettext('Guest'), submitValue: false,
                editable: false, queryMode: 'local', valueField: 'key', displayField: 'label',
                emptyText: gettext('Loading guests...'), disabled: true,
                store: { fields: ['key', 'ip', 'label', 'icon'], data: [] },
                tpl: Ext.create('Ext.XTemplate',
                    '<tpl for="."><div class="x-boundlist-item"><i class="fa {icon}"></i> {label:htmlEncode}</div></tpl>'),
                listeners: {
                    select: function(f, rec) { f.up('form').down('[name=forward_host]').setValue(rec.get('ip')); },
                    afterrender: function(combo) {
                        Proxmox.Utils.API2Request({
                            url: '/nodes/' + encodeURIComponent(node) + '/homelab-tools/guest-ips',
                            method: 'GET',
                            timeout: 60000,
                            success: function(response) {
                                if (combo.destroyed) return;
                                // bridges NPMplus can reach directly (from the CT config via proxy-status)
                                var near = {};
                                if (s.private_bridge) near[s.private_bridge] = 1;
                                var icons = { qemu: 'fa-desktop', lxc: 'fa-cube' };
                                var rows = [];
                                (response.result.data || []).forEach(function(g) {
                                    if (String(g.vmid) === String(s.ctid)) return; // NPMplus itself
                                    (g.ips || []).forEach(function(i) {
                                        rows.push({
                                            key: g.vmid + '/' + i.ip,
                                            ip: i.ip,
                                            icon: icons[g.type] || 'fa-question',
                                            near: near[i.bridge] ? 0 : 1,
                                            label: g.vmid + ' - ' + g.name + ': ' + i.ip +
                                                ' (' + [i.bridge, g.running ? '' : gettext('stopped')].filter(Boolean).join(', ') + ')',
                                        });
                                    });
                                });
                                rows.sort(function(a, b) { return a.near - b.near; });
                                combo.getStore().loadData(rows);
                                combo.setEmptyText(rows.length ? gettext('Select a guest (optional)') : gettext('No guests with a known IPv4 address'));
                                combo.setDisabled(!rows.length);
                            },
                            failure: function() {
                                if (combo.destroyed) return;
                                combo.setEmptyText(gettext('Guest list unavailable - enter the target manually'));
                            },
                        });
                    },
                },
            };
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

            var accessStore = me.accessListStore(function() { return win; });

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
                me.accessListCombo(accessStore),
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
                if (values.access_list_id && values.ssl != 1) {
                    Ext.Msg.alert(gettext('Error'), gettext('An access list needs "Let\'s Encrypt (NPMplus)", otherwise the password is sent in clear text.'));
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

        // ---- Access protection (NPMplus access lists) ----

        // Store "none" + the access lists. After loading, the combo of the dialog (getWin) gets
        // `preset` if given, else the default list (unless the user already picked one).
        accessListStore: function(getWin, preset) {
            var me = this;
            var store = Ext.create('Ext.data.Store', {
                // value field "acl", not "id": a record with an empty id gets a generated "extModel..." id
                fields: ['acl', 'name', 'default', 'satisfy_any', 'users', 'allow', 'hosts'],
                data: [{ acl: 0, name: gettext('none') }],
            });
            Proxmox.Utils.API2Request({
                url: me.api('proxy-access-lists'),
                method: 'GET',
                success: function(r) {
                    var lists = r.result.data || [];
                    store.add(lists.map(function(l) { return Ext.apply({ acl: l.id }, l); }));
                    var def = lists.filter(function(l) { return l.default; })[0];
                    var win = getWin && getWin();
                    var f = win && win.down('[name=access_list_id]');
                    if (!f) return;
                    if (preset !== undefined) {
                        f.setValue(preset);
                    } else if (def && !f.isDirty()) {
                        f.setValue(def.acl || def.id);
                    }
                },
            });
            return store;
        },

        accessListCombo: function(store) {
            return {
                xtype: 'combobox', fieldLabel: gettext('Access List'), name: 'access_list_id',
                store: store, valueField: 'acl', displayField: 'name', queryMode: 'local',
                editable: false, value: 0,
                listConfig: {
                    getInnerTpl: function() {
                        return '{name:htmlEncode}<tpl if="default"> <span style="color: #888;">(' +
                            gettext('default') + ')</span></tpl>';
                    },
                },
            };
        },

        onAccessProtection: function() {
            var me = this;
            var win;
            var current = null;

            Proxmox.Utils.API2Request({
                url: me.api('proxy-access-lists'),
                method: 'GET',
                success: function(r) {
                    current = (r.result.data || []).filter(function(l) { return l.default; })[0] || null;
                    if (!win || !current) return;
                    win.down('[name=username]').setValue((current.users || '').split(', ')[0] || 'admin');
                    win.down('[name=allow]').setValue((current.allow || '').split(', ').join('\n'));
                    win.down('#pwMode').setValue({ pwmode: 'keep' });
                    win.down('#pwMode').down('[inputValue=keep]').setDisabled(false);
                    win.down('#currentInfo').setHtml('<i class="fa fa-shield"></i> ' + Ext.String.format(
                        gettext('Existing list "{0}" (used by {1} proxy host(s)) will be updated.'),
                        Ext.htmlEncode(current.name), current.hosts || 0));
                },
            });

            win = me.formWindow(gettext('Access protection for proxy hosts'), 660, [
                {
                    xtype: 'component', margin: '0 0 10 0',
                    html: gettext('Creates an NPMplus access list: visitors from the listed addresses pass directly, everybody else must log in (user + password, HTTP basic auth). It is preselected for new proxy hosts. ACME challenges stay reachable.'),
                },
                { xtype: 'component', itemId: 'currentInfo', margin: '0 0 10 0', html: '' },
                {
                    xtype: 'textfield', fieldLabel: gettext('User name'), name: 'username', value: 'admin',
                    allowBlank: false, regex: /^[A-Za-z0-9._@-]{1,64}$/,
                    regexText: gettext('Letters, digits and . _ @ - (max. 64)'),
                },
                {
                    xtype: 'radiogroup', fieldLabel: gettext('Password'), itemId: 'pwMode', columns: 1,
                    items: [
                        { boxLabel: gettext('keep the current password'), name: 'pwmode', inputValue: 'keep', disabled: true },
                        { boxLabel: gettext('generate a random password (shown once)'), name: 'pwmode', inputValue: 'generate', checked: true },
                        { boxLabel: gettext('set my own password'), name: 'pwmode', inputValue: 'own' },
                    ],
                    listeners: {
                        change: function(rg, v) {
                            var f = rg.up('form').down('[name=password]');
                            f.setDisabled(v.pwmode !== 'own');
                            f.setHidden(v.pwmode !== 'own');
                        },
                    },
                },
                {
                    xtype: 'textfield', inputType: 'password', fieldLabel: gettext('Own password'), name: 'password',
                    minLength: 12, maxLength: 72, allowBlank: false, disabled: true, hidden: true,
                },
                PVE.homelab.addressField({
                    name: 'allow', fieldLabel: gettext('Without password from'), height: 80,
                    emptyText: '203.0.113.10\n198.51.100.0/24\n2001:db8:1::/48',
                }),
                {
                    xtype: 'component', margin: '0 0 10 155', style: 'color: #888; font-size: 0.9em;',
                    html: gettext('Fixed public IPv4/IPv6 addresses or networks (CIDR), one per line. Empty: password for everybody. With a dynamic IP from your provider this entry breaks at the next change - then you simply log in with the password.'),
                },
                {
                    xtype: 'proxmoxcheckbox', fieldLabel: gettext('Default'), name: 'default', checked: true,
                    uncheckedValue: 0, inputValue: 1, boxLabel: gettext('preselect for new proxy hosts'),
                },
                {
                    xtype: 'component', margin: '5 0 0 0',
                    html: '<div style="background: rgba(230,126,34,0.14); border-left: 4px solid #e67e22; padding: 8px 12px;">' +
                        '<i class="fa fa-exclamation-triangle"></i> ' +
                        gettext('Apps with their own clients (mobile apps, sync tools, API tokens) often cannot log in with basic auth, and the login header is not passed on to the app. Leave such hosts without access list, or add the addresses of those clients.') +
                        '</div>',
                },
            ], gettext('Save'), function(values, w) {
                var params = { username: values.username, allow: values.allow || '', default: values.default || 0 };
                if (current) params.id = current.id;
                if (values.pwmode === 'own') params.password = values.password;
                if (values.pwmode === 'generate' && current) params['new-password'] = 1;
                w.mask(gettext('Saving...'));
                Proxmox.Utils.API2Request({
                    url: me.api('proxy-access-protection'),
                    method: 'POST',
                    params: params,
                    success: function(response) {
                        var d = response.result.data;
                        w.close();
                        me.showResult(true, d.message);
                        me.loadRoutes();
                        if (d.password) me.showPassword(d);
                    },
                    failure: function(response) {
                        w.unmask();
                        Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                    },
                });
            });
        },

        // The generated password is shown exactly once: NPMplus only keeps a hash, the plugin nothing.
        showPassword: function(d) {
            var pwWin = Ext.create('Ext.window.Window', {
                title: gettext('Access protection: login'),
                modal: true,
                width: 520,
                bodyPadding: 15,
                closable: false,
                layout: { type: 'vbox', align: 'stretch' },
                items: [
                    {
                        xtype: 'component', margin: '0 0 10 0',
                        html: gettext('Store this login in your password manager now. It is shown only once; NPMplus stores only a hash. Lost it? Set a new one via "Setup → Access protection".'),
                    },
                    { xtype: 'displayfield', fieldLabel: gettext('User name'), value: Ext.htmlEncode(d.username) },
                    {
                        xtype: 'textfield', fieldLabel: gettext('Password'), itemId: 'pw', value: d.password,
                        readOnly: true, selectOnFocus: true, fieldStyle: 'font-family: monospace;',
                    },
                ],
                buttons: [
                    {
                        text: gettext('Copy password'),
                        iconCls: 'fa fa-clipboard',
                        handler: function() {
                            var f = pwWin.down('#pw');
                            var done = function() { Ext.toast(gettext('Password copied')); };
                            if (navigator.clipboard && window.isSecureContext) {
                                navigator.clipboard.writeText(d.password).then(done, function() {
                                    f.focus(); f.selectText();
                                });
                            } else {
                                f.focus(); f.selectText();
                            }
                        },
                    },
                    { text: gettext('I have stored it'), handler: function() { pwWin.close(); } },
                ],
            });
            pwWin.show();
        },

        onRouteAccess: function() {
            var me = this;
            var rec = me.getView().getSelection()[0];
            if (!rec) return;
            var win;
            var store = me.accessListStore(function() { return win; }, rec.data.access_list_id || 0);
            win = me.formWindow(Ext.String.format(gettext('Access list for {0}'), Ext.htmlEncode(rec.data.domains)), 480, [
                me.accessListCombo(store),
                {
                    xtype: 'component', margin: '5 0 0 0', style: 'color: #888; font-size: 0.9em;',
                    html: gettext('Needs SSL with "Force SSL" on the host. Create the default list via "Setup → Access protection".'),
                },
            ], gettext('Apply'), function(values, w) {
                w.mask(gettext('Saving...'));
                Proxmox.Utils.API2Request({
                    url: me.api('proxy-route-access'),
                    method: 'POST',
                    params: { id: rec.data.id, access_list_id: values.access_list_id || 0 },
                    success: function(response) {
                        w.close();
                        me.showResult(true, response.result.data.message);
                        me.loadRoutes();
                    },
                    failure: function(response) {
                        w.unmask();
                        Ext.Msg.alert(gettext('Error'), response.htmlStatus);
                    },
                });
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
