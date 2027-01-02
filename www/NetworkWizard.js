/*
 * Hotte Lab Tools for Proxmox VE - Network Wizard
 *
 * Sets up a private NAT network for guests on hosts with only a few public
 * IPs (typical rented root server, e.g. Hetzner):
 *   - new bridge without physical ports (e.g. vmbr1, 10.10.10.1/24, optional IPv6)
 *   - network reload (native PVE API, task)
 *   - masquerading of the private network via the uplink (Port Forwarding module)
 *   - optional hairpin NAT and IPv6 forwarding
 * Existing interfaces are never changed. Before applying, the pending changes
 * (diff of /etc/network/interfaces) and the NAT rules are shown; the change is
 * applied with automatic rollback (safe-begin / safe-arm, 60 s countdown).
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
            var me = this;
            me.load();
            PVE.homelab.safeCheckPending(me.node(), function() { me.load(); });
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
                    view.down('#content').setHtml(PVE.homelab.hint(PVE.homelab.errText(r), 'error'));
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
                '<table style="margin: 10px 0;"><tr style="color: #888;">' +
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
                    html: '<div style="color: #888; margin: 0 0 10px 155px;">' +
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
                    html: '<div style="color: #888; margin: 0 0 10px 155px;">' +
                        gettext('Part of the IPv6 prefix routed to this host (Hetzner: the /64 of the server; use a smaller part such as a /80 here and keep the main address on the uplink). Enables IPv6 forwarding.') + '</div>',
                },
                { xtype: 'textfield', name: 'comments', fieldLabel: gettext('Comment'), value: 'private NAT network (Hotte Lab Tools)' },
            ], gettext('Next'), function(values, win) {
                var clash = me.findOverlap(values.cidr);
                if (clash) {
                    Ext.Msg.alert(gettext('Error'), Ext.htmlEncode(Ext.String.format(
                        gettext('The network {0} overlaps with {1}. Choose another network, e.g. 10.10.10.1/24.'),
                        me.networkOf(values.cidr), clash)));
                    return;
                }
                if (!me.isPrivate(values.cidr)) {
                    Ext.Msg.confirm(gettext('Not a private network'), Ext.htmlEncode(Ext.String.format(
                        gettext('{0} is not a private network (RFC 1918: 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16). Addresses outside these ranges belong to someone on the internet and become unreachable for the guests. Continue anyway?'),
                        me.networkOf(values.cidr))), function(btn) {
                        if (btn === 'yes') {
                            me.create(values, win);
                        }
                    });
                    return;
                }
                me.create(values, win);
            });
        },

        // Step 1: create the bridge (pending change only), then show the preview
        create: function(values, win) {
            var me = this;
            var base = '/nodes/' + encodeURIComponent(me.node()) + '/network';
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
                failure: function(r) {
                    win.unmask();
                    Ext.Msg.alert(gettext('Error'), r.htmlStatus);
                    me.load();
                },
                success: function() {
                    Proxmox.Utils.API2Request({
                        url: base,
                        method: 'GET',
                        failure: function(r) {
                            win.close();
                            me.discard(gettext('Could not read the pending changes') + ': ' + r.htmlStatus);
                        },
                        success: function(r) {
                            win.close();
                            me.preview(values, r.result.changes || '');
                        },
                    });
                },
            });
        },

        // Cancel: drop the pending network changes (DELETE /network = "Revert" in System -> Network)
        discard: function(errorHtml) {
            var me = this;
            Proxmox.Utils.API2Request({
                url: '/nodes/' + encodeURIComponent(me.node()) + '/network',
                method: 'DELETE',
                callback: function() {
                    if (errorHtml) {
                        Ext.Msg.alert(gettext('Error'), errorHtml);
                    }
                    me.load();
                },
            });
        },

        // Step 2: show diff + NAT rules, second confirmation
        preview: function(values, changes) {
            var me = this;
            var nat = me.natPreview(values);
            var lines = [gettext('Network configuration') + ' (/etc/network/interfaces):', '', changes || gettext('(no changes)')];
            if (nat.length) {
                lines.push('', gettext('NAT rules') + ':', '');
                lines = lines.concat(nat);
            }
            PVE.homelab.previewWindow({
                title: Ext.String.format(gettext('Create {0}: preview'), values.iface),
                intro: gettext('These changes will be applied. Existing interfaces stay as they are.'),
                lines: lines,
                warning: gettext('After applying you have 60 seconds to confirm that the host is still reachable; otherwise the previous network and NAT configuration is restored automatically.'),
                warnLevel: 'info',
                applyText: gettext('Apply'),
                onCancel: function() {
                    me.discard();
                },
                onApply: function(pwin) {
                    Ext.Msg.confirm(gettext('Apply network configuration'),
                        Ext.htmlEncode(Ext.String.format(gettext('Apply the new network {0} now? It is reverted automatically unless you confirm within 60 seconds.'), values.iface)),
                        function(btn) {
                            if (btn === 'yes') {
                                me.apply(values, pwin);
                            }
                        });
                },
            });
        },

        // Step 3: snapshot + rollback timer, reload network, NAT, then restart the countdown
        apply: function(values, win) {
            var me = this;
            var node = me.node();
            var base = '/nodes/' + encodeURIComponent(node) + '/network';
            var source = me.networkOf(values.cidr);
            var rb = null;

            var fail = function(msgHtml) {
                var done = function(extra) {
                    if (win && !win.destroyed) {
                        win.close();
                    }
                    Ext.Msg.alert(gettext('Error'), msgHtml + (extra ? '<br><br>' + extra : ''));
                    me.load();
                };
                if (!rb) {
                    done();
                    return;
                }
                win.mask(gettext('Reverting ...'));
                Proxmox.Utils.API2Request({
                    url: me.api('safe-revert'),
                    method: 'POST',
                    params: { id: rb.id },
                    timeout: 200000,
                    success: function() { done(Ext.htmlEncode(gettext('The previous configuration was restored.'))); },
                    failure: function(r) { done(Ext.htmlEncode(gettext('Automatic revert failed, the rollback timer restores it')) + ': ' + r.htmlStatus); },
                });
            };

            var natCalls = function() {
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
                return calls;
            };

            var confirmStep = function() {
                win.mask(gettext('Starting the 60 s countdown...'));
                Proxmox.Utils.API2Request({
                    url: me.api('safe-arm'),
                    method: 'POST',
                    params: { id: rb.id, timeout: 60 },
                    failure: function(r) { fail(r.htmlStatus); },
                    success: function(r) {
                        win.close();
                        PVE.homelab.safeConfirm(r.result.data, {
                            title: gettext('Keep the new network?'),
                            text: Ext.String.format(gettext('Network {0} was created and NAT is set up.'), values.iface),
                            onDone: function(result) {
                                me.setStatus(PVE.homelab.resultHtml(result === 'kept', result === 'kept'
                                    ? Ext.String.format(gettext('Network {0} created.'), values.iface)
                                    : Ext.String.format(gettext('Network {0} was reverted.'), values.iface)));
                                me.load();
                            },
                        });
                    },
                });
            };

            var nextNat = function(calls) {
                var c = calls.shift();
                if (!c) {
                    confirmStep();
                    return;
                }
                Proxmox.Utils.API2Request({
                    url: c.url, method: 'POST', params: c.params,
                    failure: function(r) { fail(r.htmlStatus); },
                    success: function() { nextNat(calls); },
                });
            };

            // wait for the reload task (no task viewer: the rollback timer is already running)
            var waitTask = function(upid, tries) {
                Proxmox.Utils.API2Request({
                    url: '/nodes/' + encodeURIComponent(node) + '/tasks/' + encodeURIComponent(upid) + '/status',
                    method: 'GET',
                    failure: function() {
                        if (tries > 0) {
                            Ext.defer(function() { waitTask(upid, tries - 1); }, 1000);
                        } else {
                            fail(Ext.htmlEncode(gettext('Lost the connection while applying the network configuration.')));
                        }
                    },
                    success: function(r) {
                        var st = r.result.data || {};
                        if (st.status === 'running') {
                            if (tries > 0) {
                                Ext.defer(function() { waitTask(upid, tries - 1); }, 1000);
                            } else {
                                fail(Ext.htmlEncode(gettext('Applying the network configuration takes too long, see the task log.')));
                            }
                            return;
                        }
                        if (st.exitstatus !== 'OK') {
                            fail(Ext.htmlEncode(gettext('Applying the network configuration failed, see the task log') + ': ' + (st.exitstatus || '')));
                            return;
                        }
                        win.mask(gettext('Setting up NAT...'));
                        nextNat(natCalls());
                    },
                });
            };

            win.mask(gettext('Saving the current configuration...'));
            Proxmox.Utils.API2Request({
                url: me.api('safe-begin'),
                method: 'POST',
                // generous safety net while the steps run; restarted with 60 s afterwards
                params: { kind: 'network', timeout: 180, description: 'Network Wizard: ' + values.iface },
                failure: function(r) {
                    win.close();
                    me.discard(r.htmlStatus);
                },
                success: function(r) {
                    rb = r.result.data;
                    win.mask(gettext('Applying network configuration...'));
                    Proxmox.Utils.API2Request({
                        url: base,
                        method: 'PUT',
                        failure: function(r2) { fail(r2.htmlStatus); },
                        success: function(r2) {
                            var upid = r2.result.data;
                            if (upid) {
                                waitTask(upid, 120);
                            } else {
                                win.mask(gettext('Setting up NAT...'));
                                nextNat(natCalls());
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

        // "10.10.10.1/24" -> { ip: <uint32>, len: 24 }
        parseV4: function(cidr) {
            var m = /^(\d+)\.(\d+)\.(\d+)\.(\d+)(?:\/(\d+))?$/.exec(cidr || '');
            if (!m) {
                return null;
            }
            return {
                ip: (((+m[1]) << 24) >>> 0) + ((+m[2]) << 16) + ((+m[3]) << 8) + (+m[4]),
                len: m[5] === undefined ? 32 : parseInt(m[5], 10),
            };
        },

        // true if the networks of a and b overlap (compared with the shorter prefix)
        overlaps: function(a, b) {
            var len = Math.min(a.len, b.len);
            var mask = len === 0 ? 0 : (0xffffffff << (32 - len)) >>> 0;
            return ((a.ip & mask) >>> 0) === ((b.ip & mask) >>> 0);
        },

        // interface/address the new network collides with, or null
        findOverlap: function(cidr) {
            var me = this;
            var n = me.parseV4(cidr);
            if (!n) {
                return null;
            }
            var used = [];
            (me.ifaces || []).forEach(function(i) {
                if (i.cidr) {
                    used.push([i.iface, i.cidr]);
                }
            });
            ((me.nat || {}).interfaces || []).forEach(function(i) {
                (i.ips || []).forEach(function(ip) { used.push([i.name, ip]); });
            });
            var hit = used.find(function(u) {
                var o = me.parseV4(u[1]);
                return o && me.overlaps(n, o);
            });
            return hit ? hit[0] + ' (' + hit[1] + ')' : null;
        },

        // inside 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16 (RFC 1918)
        isPrivate: function(cidr) {
            var me = this;
            var n = me.parseV4(cidr);
            return !!n && ['10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16'].some(function(p) {
                var r = me.parseV4(p);
                return n.len >= r.len && me.overlaps(n, r);
            });
        },

        // NAT changes of the wizard as nftables lines (preview only)
        natPreview: function(values) {
            var lines = [];
            var source = this.networkOf(values.cidr);
            if (values.masquerade == 1) {
                lines.push('ip saddr ' + source + ' oifname "' + values.uplink + '" masquerade comment "masq ' + values.iface + '"');
                if (values.hairpin == 1) {
                    lines.push('# hairpin NAT on: forwards are also reachable from the guests via the public IP');
                }
            }
            if (values.cidr6) {
                lines.push('# sysctl net.ipv6.conf.all.forwarding = 1, net.ipv6.conf.' + values.uplink + '.accept_ra = 2');
            }
            return lines;
        },
    },

    tbar: [
        { text: gettext('Create private NAT network'), iconCls: 'fa fa-magic', handler: 'onCreate' },
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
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
