/*
 * Hotte Lab Tools for Proxmox VE - Login Protection
 *
 * fail2ban for the Proxmox VE login (pvedaemon journal, port 8006) and SSH: install,
 * settings, banned addresses (unban), failed logins of the last 24 hours. Per node.
 *
 * Integrates into: Node -> "Login Protection" tab
 * API endpoints: GET/POST /nodes/{node}/homelab-tools/login-protection,
 *   POST login-protection-install (worker task), POST login-protection-unban
 */

Ext.define('PVE.homelab.LoginProtectionPanel', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabLoginProtection',

    title: gettext('Login Protection'),
    layout: { type: 'vbox', align: 'stretch' },
    scrollable: 'y', // tables keep their minimum height, the tab scrolls when they do not fit

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            this.load();
        },

        load: function() {
            var me = this;
            var view = me.getView();
            view.down('#statusBar').setHtml('<i class="fa fa-spinner fa-spin"></i> ' + gettext('Loading...'));
            var fetch = function(client) {
                Proxmox.Utils.API2Request({
                    url: PVE.homelab.api(view, 'login-protection'),
                    method: 'GET',
                    params: client ? { client: client } : {},
                    timeout: 60000,
                    success: function(response) {
                        if (view.destroyed) return;
                        me.data = response.result.data;
                        me.render(me.data);
                        view.down('#statusBar').setHtml('');
                    },
                    failure: function(response) {
                        if (view.destroyed) return;
                        view.down('#statusBar').setHtml(PVE.homelab.resultHtml(false, PVE.homelab.errText(response)));
                    },
                });
            };
            // The browser's address as seen by the node the GUI is connected to: a request forwarded
            // to another node (proxyto) would only show the address of this node there.
            Proxmox.Utils.API2Request({
                url: '/nodes/' + encodeURIComponent(Proxmox.NodeName) + '/homelab-tools/my-addresses',
                method: 'GET',
                success: function(r) { fetch((r.result.data || {}).client_ip || ''); },
                failure: function() { fetch(''); },
            });
        },

        render: function(d) {
            var me = this;
            var view = me.getView();
            var cfg = d.config || {};
            var jail = function(name) {
                return (d.jails || []).filter(function(j) { return j.name === name; })[0];
            };
            var pve = jail('hotte-pve');
            var ssh = jail('sshd');

            var cards = [];
            if (!d.installed) {
                cards.push(PVE.homelab.card('fail2ban', gettext('not installed'), 'fa-times-circle', '#999'));
            } else {
                cards.push(PVE.homelab.card('fail2ban', (d.running ? gettext('running') : gettext('stopped')) +
                    (d.version ? ' (' + d.version + ')' : ''), d.running ? 'fa-check-circle' : 'fa-exclamation-circle',
                    d.running ? '#27ae60' : '#e74c3c'));
            }
            var jailCard = function(label, j) {
                if (!j) {
                    return PVE.homelab.card(label, gettext('off'), 'fa-unlock', '#999');
                }
                return PVE.homelab.card(label, Ext.String.format(gettext('on - {0} banned, {1} failed'),
                    j.currently_banned || 0, j.currently_failed || 0), 'fa-lock', (j.currently_banned ? '#e67e22' : '#27ae60'));
            };
            cards.push(jailCard(gettext('Proxmox VE login (port 8006)'), pve));
            cards.push(jailCard('SSH', ssh));

            var hints = [];
            if (!d.installed) {
                hints.push(PVE.homelab.hint(gettext('fail2ban is not installed on this node. "Install and enable" installs it from the Debian repositories and applies the settings.'), 'info'));
            } else if (!d.managed) {
                hints.push(PVE.homelab.hint(gettext('fail2ban is installed, but not configured by this plugin yet (Debian only protects SSH, without exceptions for your networks). Open "Settings" and save.'), 'warn'));
            } else if (!d.running) {
                hints.push(PVE.homelab.hint(gettext('fail2ban is not running. Save the settings again to start it, or check: journalctl -u fail2ban'), 'error'));
            }
            if (d.installed && d.client_ip && !d.client_ignored) {
                hints.push(PVE.homelab.hint(Ext.String.format(gettext('Your current address {0} is not on the never-ban list: after {1} wrong passwords you would lock yourself out for {2} minutes. Add it in "Settings" (Never ban) or save it as "my address".'),
                    d.client_ip, cfg.maxretry, cfg.bantime), 'warn'));
            }
            if (d.managed) {
                var scope = [cfg.all_ports ? gettext('all ports of this node') : gettext('the protected port')];
                if (cfg.forwards) {
                    scope.push(gettext('forwarded traffic'));
                }
                hints.push('<div style="color: #888; margin-top: 6px;">' + Ext.htmlEncode(
                    Ext.String.format(gettext('A ban blocks: {0}.'), scope.join(' + '))) + '</div>');
            }
            hints.push('<div style="color: #888; margin-top: 6px;">' + Ext.htmlEncode(gettext(
                'Locked out? On the console or via SSH: fail2ban-client unban --all. Behind the reverse proxy (NPMplus) Proxmox VE sees the proxy as client: its addresses are never banned, so logins through the proxy are not limited here. fail2ban works per node: set it up on every node reachable from outside.')) + '</div>');

            view.down('#statusContent').setHtml(
                '<div style="display: flex; gap: 10px; flex-wrap: wrap; margin-bottom: 8px;">' + cards.join('') + '</div>' + hints.join(''));

            var banned = [];
            (d.jails || []).forEach(function(j) {
                (j.banned || []).forEach(function(b) {
                    banned.push({ jail: j.name, ip: b.ip, until: b.until });
                });
            });
            view.down('#banGrid').getStore().loadData(banned);
            var bannedIps = {};
            banned.forEach(function(b) { bannedIps[b.ip] = true; });
            view.down('#failGrid').getStore().loadData((d.recent_failures || []).map(function(f) {
                return Ext.apply({ banned: !!bannedIps[f.ip] }, f);
            }));
            view.down('#failGrid').getView().emptyText = d.recent_failures_hidden
                ? '<div class="x-grid-empty">' + gettext('Needs the privilege Sys.Syslog (like the system log).') + '</div>'
                : '<div class="x-grid-empty">' + gettext('No failed logins.') + '</div>';
            view.down('#failGrid').getView().refresh();

            view.down('#installBtn').setHidden(!!d.installed);
            view.down('#settingsBtn').setDisabled(!d.installed);
            view.down('#unbanAllBtn').setDisabled(!banned.length);
        },

        settingsDialog: function(install) {
            var me = this;
            var view = me.getView();
            var cfg = (me.data && me.data.config) || {};
            var check = function(name, label, tip) {
                return {
                    xtype: 'checkbox', name: name, inputValue: 1, uncheckedValue: 0, value: !!cfg[name],
                    boxLabel: Ext.htmlEncode(label) + (tip ? ' <i class="fa fa-info-circle" style="color: #888;" data-qtip="' +
                        Ext.htmlEncode(tip) + '"></i>' : ''),
                    fieldLabel: '', hideEmptyLabel: false,
                };
            };
            var num = function(name, label, min, max) {
                return { xtype: 'numberfield', name: name, fieldLabel: label, minValue: min, maxValue: max,
                    allowDecimals: false, allowBlank: false, value: cfg[name], width: 300, anchor: '' };
            };
            PVE.homelab.formWindow(install ? gettext('Install fail2ban and enable login protection') : gettext('Login protection settings'), 660, [
                { xtype: 'displayfield', fieldLabel: gettext('Protect'), value: '' },
                check('enabled', gettext('Proxmox VE login (GUI and API, port 8006)')),
                check('ssh', gettext('SSH'), gettext('Debian enables the SSH jail when fail2ban is installed; here you can switch it off.')),
                num('maxretry', gettext('Failed logins until ban'), 3, 20),
                num('findtime', gettext('Within (minutes)'), 1, 1440),
                num('bantime', gettext('Ban for (minutes)'), 1, 10080),
                check('increment', gettext('Ban repeat offenders longer (doubling, at most 1 week)')),
                { xtype: 'displayfield', fieldLabel: gettext('A ban blocks'), value: gettext('the protected port (8006 or SSH), optionally also:') },
                check('all_ports', gettext('All ports of this node (tcp and udp)'),
                    gettext('A banned address cannot reach any service of the host. If you lock yourself out, SSH is blocked too: only the console helps then.')),
                check('forwards', gettext('Also forwarded traffic (port forwards to guests, routed traffic)'),
                    gettext('Port forwards (e.g. 80/443 to NPMplus) bypass the host ports: with this the banned address cannot reach the forwarded services either. Guests on a bridge without NAT are only covered when the Proxmox VE firewall is on.')),
                { xtype: 'displayfield', fieldLabel: gettext('Never ban'), value: '' },
                check('ignore_mine', gettext("My addresses (stored with 'Save as my addresses')")),
                check('ignore_private', gettext('Private networks (10/8, 172.16/12, 192.168/16, 100.64/10, fc00::/7, fe80::/10)'),
                    gettext('Recommended at home: a typo on the LAN cannot lock you out. Switch it off if the node is only reachable over the internet and attacks may also come from private networks.')),
                PVE.homelab.addressField({
                    name: 'ignore', fieldLabel: gettext('Also never ban'), height: 70,
                    value: (cfg.ignore || []).join('\n'),
                    emptyText: '203.0.113.10\n198.51.100.0/24',
                }),
                {
                    xtype: 'component', margin: '0 0 0 155', style: 'color: #888; font-size: 0.9em;',
                    html: Ext.htmlEncode(gettext('Always never banned: localhost, the NPMplus container on this node and the cluster nodes. Bans use nftables (Debian default of fail2ban).')),
                },
            ], install ? gettext('Install and enable') : gettext('Save and apply'), function(values, win) {
                values.ignore = values.ignore || '';
                PVE.homelab.request({
                    url: PVE.homelab.api(view, install ? 'login-protection-install' : 'login-protection'),
                    params: values,
                    win: win,
                    timeout: 120000,
                    success: function(data) {
                        if (install) {
                            PVE.homelab.showTask(data, function() { me.load(); });
                        } else {
                            Ext.toast(Ext.htmlEncode(data.message));
                            me.load();
                        }
                    },
                });
            });
        },

        onInstall: function() { this.settingsDialog(true); },
        onSettings: function() { this.settingsDialog(false); },
        onRefresh: function() { this.load(); },

        unban: function(params, text) {
            var me = this;
            var view = me.getView();
            Ext.Msg.confirm(gettext('Unban'), Ext.htmlEncode(text), function(btn) {
                if (btn !== 'yes') return;
                PVE.homelab.request({
                    url: PVE.homelab.api(view, 'login-protection-unban'),
                    params: params,
                    success: function(data) {
                        Ext.toast(Ext.htmlEncode(data.message));
                        me.load();
                    },
                });
            });
        },

        onUnban: function() {
            var rec = this.getView().down('#banGrid').getSelection()[0];
            if (!rec) return;
            this.unban({ ip: rec.get('ip'), jail: rec.get('jail') },
                Ext.String.format(gettext('Lift the ban of {0} ({1})?'), rec.get('ip'), rec.get('jail')));
        },

        onUnbanAll: function() {
            this.unban({}, gettext('Lift all bans of all jails on this node?'));
        },
    },

    tbar: [
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        { text: gettext('Install and enable'), itemId: 'installBtn', iconCls: 'fa fa-download', hidden: true, handler: 'onInstall' },
        { text: gettext('Settings'), itemId: 'settingsBtn', iconCls: 'fa fa-cog', disabled: true, handler: 'onSettings' },
        { text: gettext('Unban all'), itemId: 'unbanAllBtn', iconCls: 'fa fa-unlock', disabled: true, handler: 'onUnbanAll' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
    ],

    items: [
        { xtype: 'component', itemId: 'statusContent', padding: '10 15 10 15', html: '' },
        {
            xtype: 'grid',
            itemId: 'banGrid',
            title: gettext('Banned addresses'),
            flex: 1,
            minHeight: 150,
            viewConfig: { stripeRows: true, deferEmptyText: false },
            emptyText: gettext('No address is banned.'),
            store: { fields: ['jail', 'ip', 'until'], sorters: ['jail', 'ip'], data: [] },
            tbar: [{
                text: gettext('Unban'), iconCls: 'fa fa-unlock', itemId: 'unbanBtn', disabled: true, handler: 'onUnban',
            }],
            listeners: {
                selectionchange: function(grid, sel) { this.down('#unbanBtn').setDisabled(!sel.length); },
            },
            columns: [
                { text: gettext('Address'), dataIndex: 'ip', flex: 1, renderer: Ext.htmlEncode },
                {
                    text: gettext('Jail'), dataIndex: 'jail', width: 200,
                    renderer: function(v) {
                        var names = { 'hotte-pve': gettext('Proxmox VE login'), sshd: 'SSH' };
                        return Ext.htmlEncode(names[v] || v);
                    },
                },
                { text: gettext('Banned until'), dataIndex: 'until', width: 180, renderer: function(v) { return Ext.htmlEncode(v || '-'); } },
            ],
        },
        {
            xtype: 'grid',
            itemId: 'failGrid',
            title: gettext('Failed Proxmox VE logins (last 24 hours)'),
            flex: 1,
            minHeight: 150,
            viewConfig: { stripeRows: true, deferEmptyText: false },
            emptyText: gettext('No failed logins.'),
            store: { fields: ['ip', 'count', 'users', 'last', 'banned'], sorters: [{ property: 'count', direction: 'DESC' }], data: [] },
            columns: [
                { text: gettext('Address'), dataIndex: 'ip', flex: 1, renderer: Ext.htmlEncode },
                { text: gettext('Failed'), dataIndex: 'count', width: 90 },
                { text: gettext('User names'), dataIndex: 'users', flex: 1, renderer: Ext.htmlEncode },
                { text: gettext('Last'), dataIndex: 'last', width: 200, renderer: Ext.htmlEncode },
                {
                    text: gettext('Banned'), dataIndex: 'banned', width: 90,
                    renderer: function(v) {
                        return v ? '<span style="color: #e67e22;"><i class="fa fa-lock"></i> ' + gettext('yes') + '</span>' : '-';
                    },
                },
            ],
        },
    ],
});

Ext.define('PVE.homelab.LoginProtectionTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabLoginProtection',
            title: gettext('Login Protection'),
            iconCls: 'fa fa-user-secret',
            itemId: 'homelab-login',
        });
    },
});
