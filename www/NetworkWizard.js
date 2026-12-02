/*
 * Hotte Lab Tools for Proxmox VE - Network Wizard
 *
 * Sets up a private NAT network for guests on hosts with only a few public
 * IPs (typical rented root server, e.g. Hetzner):
 *   - new bridge without physical ports (e.g. vmbr1, 10.10.10.1/24, optional IPv6)
 *   - network reload (native PVE API, task)
 *   - masquerading of the private network via the uplink (Port Forwarding module)
 *   - optional hairpin NAT and IPv6 forwarding
 * Existing interfaces are never changed.
 *
 * Integrates into: Node -> Hotte Lab Tools -> "Network Wizard"
 * APIs: native /nodes/{node}/network, plugin nat-status / nat-masquerade / nat-options
 */

Ext.define('PVE.homelab.NetworkWizardPanel', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabNetworkWizard',

    title: gettext('Network Wizard'),
    scrollable: true,

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function() {
            this.load();
        },

        node: function() {
            return PVE.homelab.getNode(this.getView());
        },

        api: function(path) {
            return PVE.homelab.api(this.getView(), path);
        },

        setStatus: function(html) {
            this.getView().down('#statusBar')?.setHtml(html);
        },

        load: function() {
            var me = this;
            var view = me.getView();
            var done = 0;
            var finish = function() {
                if (++done === 2) {
                    me.render();
                }
            };
            Proxmox.Utils.API2Request({
                url: '/nodes/' + encodeURIComponent(me.node()) + '/network',
                method: 'GET',
                success: function(r) {
                    me.ifaces = r.result.data || [];
                    me.pendingChanges = r.result.changes || '';
                    finish();
                },
                failure: function(r) {
                    me.ifaces = [];
                    view.down('#content').setHtml(PVE.homelab.hint(r.htmlStatus, 'error'));
                },
            });
            Proxmox.Utils.API2Request({
                url: me.api('nat-status'),
                method: 'GET',
                success: function(r) {
                    me.nat = r.result.data || {};
                    finish();
                },
                failure: function() {
                    me.nat = {};
                    finish();
                },
            });
        },

        render: function() {
            var me = this;
            var nat = me.nat || {};
            var bridges = (me.ifaces || []).filter(function(i) { return i.type === 'bridge' || i.type === 'OVSBridge'; });
            bridges.sort(function(a, b) { return a.iface.localeCompare(b.iface); });

            var rows = bridges.map(function(b) {
                var masq = (nat.masquerade || []).filter(function(m) {
                    return b.cidr && me.networkOf(b.cidr) === m.source;
                });
                return '<tr>' +
                    '<td style="padding: 4px 12px 4px 0;"><b>' + Ext.htmlEncode(b.iface) + '</b></td>' +
                    '<td style="padding: 4px 12px 4px 0;">' + Ext.htmlEncode(b.cidr || '-') + '</td>' +
                    '<td style="padding: 4px 12px 4px 0;">' + Ext.htmlEncode(b.cidr6 || '-') + '</td>' +
                    '<td style="padding: 4px 12px 4px 0;">' + Ext.htmlEncode(b.bridge_ports || gettext('none (private)')) + '</td>' +
                    '<td style="padding: 4px 0;">' + (masq.length ? '<i class="fa fa-check" style="color: #27ae60;"></i> NAT ' +
                        Ext.htmlEncode(masq.map(function(m) { return m.oif; }).join(', ')) : '') + '</td>' +
                    '</tr>';
            });

            var html = [
                '<div style="max-width: 900px;">',
                '<p>' + Ext.htmlEncode(gettext('Creates a private network for guests behind the public IP of this host: a new bridge without physical ports, masquerading (outgoing NAT) via the uplink and optionally hairpin NAT and routed IPv6. Existing interfaces are not changed. Incoming connections are then set up under Port Forwarding (or via the Reverse Proxy).')) + '</p>',
                '<table style="margin: 10px 0;"><tr style="color: #666;">' +
                    '<td style="padding-right: 12px;">' + gettext('Bridge') + '</td><td style="padding-right: 12px;">IPv4</td>' +
                    '<td style="padding-right: 12px;">IPv6</td><td style="padding-right: 12px;">' + gettext('Ports') + '</td><td></td></tr>' +
                    rows.join('') + '</table>',
                PVE.homelab.hint(gettext('Hetzner and similar providers: guests bridged directly to the uplink with an additional public IP need the virtual MAC from the provider\'s robot/console, otherwise the traffic is blocked. The private NAT network created here needs no extra IPs or MACs.'), 'info'),
            ];
            if (nat.nft_installed === 0) {
                html.push(PVE.homelab.hint(gettext('nftables is not installed: apt install nftables'), 'error'));
            }
            html.push('</div>');
            me.getView().down('#content').setHtml(html.join(''));
        },

        // "10.10.10.1/24" -> "10.10.10.0/24"
        networkOf: function(cidr) {
            var m = /^(\d+)\.(\d+)\.(\d+)\.(\d+)\/(\d+)$/.exec(cidr || '');
            if (!m) {
                return '';
            }
            var len = parseInt(m[5], 10);
            var ip = ((+m[1] << 24) >>> 0) + (+m[2] << 16) + (+m[3] << 8) + (+m[4]);
            var mask = len === 0 ? 0 : (0xffffffff << (32 - len)) >>> 0;
            var net = (ip & mask) >>> 0;
            return [net >>> 24, (net >>> 16) & 255, (net >>> 8) & 255, net & 255].join('.') + '/' + len;
        },

        nextBridge: function() {
            var used = {};
            (this.ifaces || []).forEach(function(i) { used[i.iface] = true; });
            for (var n = 1; n < 1000; n++) {
                if (!used['vmbr' + n]) {
                    return 'vmbr' + n;
                }
            }
            return '';
        },

        onCreate: function() {
            var me = this;
            var nat = me.nat || {};
            if (me.pendingChanges) {
                Ext.Msg.alert(gettext('Pending changes'), gettext('There are pending network changes on this node (System -> Network). Apply or revert them first, the wizard reloads the network configuration.'));
                return;
            }
            var ifs = (nat.interfaces || []).map(function(i) { return [i.name, i.name + ' (' + (i.ips || []).join(', ') + ')']; });
            var def = (nat.interfaces || []).find(function(i) { return i.default_route; });
            if (!ifs.length) {
                ifs = [['vmbr0', 'vmbr0']];
            }

            PVE.homelab.formWindow(gettext('Create private NAT network'), 600, [
                {
                    xtype: 'textfield', name: 'iface', fieldLabel: gettext('New bridge'), value: me.nextBridge(),
                    allowBlank: false, regex: /^vmbr\d{1,4}$/, regexText: 'vmbrN',
                },
                {
                    xtype: 'textfield', name: 'cidr', fieldLabel: gettext('IPv4 of the host (CIDR)'), value: '10.10.10.1/24',
                    allowBlank: false, vtype: 'IPCIDRAddress',
                },
                {
                    xtype: 'component',
                    html: '<div style="color: #666; margin: 0 0 10px 155px;">' +
                        gettext('Gateway address for the guests. Guests use e.g. 10.10.10.2-254/24 with gateway 10.10.10.1.') + '</div>',
                },
                {
                    xtype: 'proxmoxKVComboBox', name: 'uplink', fieldLabel: gettext('Uplink (public)'), comboItems: ifs,
                    value: def ? def.name : ifs[0][0], editable: true, allowBlank: false, deleteEmpty: false,
                },
                {
                    xtype: 'proxmoxcheckbox', name: 'masquerade', fieldLabel: gettext('Internet access'), checked: true,
                    inputValue: 1, uncheckedValue: 0, boxLabel: gettext('masquerade the network via the uplink'),
                },
                {
                    xtype: 'proxmoxcheckbox', name: 'hairpin', fieldLabel: 'Hairpin NAT', checked: true,
                    inputValue: 1, uncheckedValue: 0, boxLabel: gettext('guests reach port forwards via the public IP'),
                },
                {
                    xtype: 'textfield', name: 'cidr6', fieldLabel: gettext('IPv6 of the host (CIDR)'),
                    vtype: 'IP6CIDRAddress', emptyText: gettext('optional, e.g.') + ' 2001:db8:1:2:1::1/80',
                },
                {
                    xtype: 'component',
                    html: '<div style="color: #666; margin: 0 0 10px 155px;">' +
                        gettext('Part of the IPv6 prefix routed to this host (Hetzner: the /64 of the server; use a smaller part such as a /80 here and keep the main address on the uplink). Enables IPv6 forwarding.') + '</div>',
                },
                { xtype: 'textfield', name: 'comments', fieldLabel: gettext('Comment'), value: 'private NAT network (Hotte Lab Tools)' },
            ], gettext('Create'), function(values, win) {
                me.create(values, win);
            });
        },

        create: function(values, win) {
            var me = this;
            var base = '/nodes/' + encodeURIComponent(me.node()) + '/network';
            var source = me.networkOf(values.cidr);
            var steps = [];

            var fail = function(r) {
                win.unmask();
                Ext.Msg.alert(gettext('Error'), r.htmlStatus);
                me.load();
            };
            var natStep = function() {
                var calls = [];
                if (values.masquerade == 1) {
                    calls.push({ url: me.api('nat-masquerade'), params: { source: source, oif: values.uplink, comment: values.iface } });
                }
                var opts = {};
                if (values.masquerade == 1) {
                    opts.hairpin = values.hairpin == 1 ? 1 : 0;
                }
                if (values.cidr6) {
                    opts.ipv6_forward = 1;
                    opts.ipv6_uplink = values.uplink;
                }
                if (Object.keys(opts).length) {
                    calls.push({ url: me.api('nat-options'), params: opts });
                }
                var next = function() {
                    var c = calls.shift();
                    if (!c) {
                        win.close();
                        me.setStatus(PVE.homelab.resultHtml(true, Ext.String.format(gettext('Network {0} created.'), values.iface) + ' ' + steps.join(', ')));
                        me.load();
                        return;
                    }
                    Proxmox.Utils.API2Request({
                        url: c.url, method: 'POST', params: c.params, failure: fail,
                        success: function() { next(); },
                    });
                };
                next();
            };

            var params = {
                type: 'bridge',
                iface: values.iface,
                cidr: values.cidr,
                autostart: 1,
            };
            if (values.cidr6) {
                params.cidr6 = values.cidr6;
            }
            if (values.comments) {
                params.comments = values.comments;
            }

            win.mask(gettext('Creating bridge...'));
            Proxmox.Utils.API2Request({
                url: base,
                method: 'POST',
                params: params,
                failure: fail,
                success: function() {
                    steps.push(gettext('bridge created'));
                    win.mask(gettext('Applying network configuration...'));
                    Proxmox.Utils.API2Request({
                        url: base,
                        method: 'PUT',
                        failure: fail,
                        success: function(r) {
                            var upid = r.result.data;
                            var cont = function(ok) {
                                if (ok === false) {
                                    win.unmask();
                                    Ext.Msg.alert(gettext('Error'), gettext('Applying the network configuration failed, see the task log.'));
                                    me.load();
                                    return;
                                }
                                steps.push(gettext('network reloaded'));
                                win.mask(gettext('Setting up NAT...'));
                                natStep();
                            };
                            if (upid) {
                                PVE.homelab.showTask(upid, function(success) { cont(success); });
                            } else {
                                cont(true);
                            }
                        },
                    });
                },
            });
        },

        onRefresh: function() {
            this.setStatus('');
            this.load();
        },
    },

    tbar: [
        { text: gettext('Create private NAT network'), iconCls: 'fa fa-magic', handler: 'onCreate' },
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #666;' },
    ],

    items: [
        {
            xtype: 'component',
            itemId: 'content',
            padding: '10 15',
            html: '<i class="fa fa-spinner fa-spin"></i> ' + gettext('Loading...'),
        },
    ],
});

Ext.define('PVE.homelab.NetworkWizardTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabNetworkWizard',
            title: gettext('Network Wizard'),
            iconCls: 'fa fa-sitemap',
            itemId: 'homelab-netwizard',
            requiredCaps: ['nodes', 'Sys.Modify'],
        });
    },
});
