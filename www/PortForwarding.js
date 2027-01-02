/*
 * Hotte Lab Tools for Proxmox VE - Port Forwarding / NAT
 *
 * Port forwards (DNAT) from a public interface to guests on a private bridge,
 * and masquerading (outgoing NAT) of private networks. Typical for a root
 * server with one public IP. Presets: Web, SSH 2222, WireGuard, Plex, Minecraft.
 * Forwards on the uplink (interface with the default route) are shown as a
 * preview first and applied with automatic rollback (60 s countdown); management
 * ports of the host (22, 8006, 3128, 5900-5999, 60000-60050) need an explicit "force".
 *
 * Integrates into: Node -> "Port Forwarding" tab
 * API endpoints:
 *   GET           /nodes/{node}/homelab-tools/nat-status
 *   POST, DELETE  /nodes/{node}/homelab-tools/nat-forward
 *   POST, DELETE  /nodes/{node}/homelab-tools/nat-masquerade
 */

// Guest(s) that own an address, for the tables: "100 pihole" with type icon; grid = the grid
// (grid view from the renderer arguments), its panel holds guestMap from guest-ips.
PVE.homelab.guestLabel = function(gridView, ip) {
    var panel = gridView && gridView.up ? gridView.up('pveHomelabPortForwarding') : null;
    var map = panel ? panel.guestMap : undefined;
    if (!map) { return '<span style="color: #999;"><i class="fa fa-spinner fa-spin"></i></span>'; }
    var list = map[String(ip || '')] || [];
    if (!list.length) {
        return '<span style="color: #999;" data-qtip="' + Ext.htmlEncode(gettext('No guest with this address found (or no permission to see it).')) + '">' + gettext('unknown') + '</span>';
    }
    var icons = { qemu: 'fa-desktop', lxc: 'fa-cube' };
    return list.map(function(g) {
        return '<i class="fa ' + (icons[g.type] || 'fa-question') + '"></i> ' + Ext.htmlEncode(g.vmid + ' ' + (g.name || '')) +
            (g.running ? '' : ' <span style="color: #999;">(' + gettext('stopped') + ')</span>');
    }).join(', ') + (list.length > 1 ? ' <i class="fa fa-exclamation-triangle" style="color: #e67e22;" data-qtip="' +
        Ext.htmlEncode(gettext('Several guests use this address.')) + '"></i>' : '');
};

Ext.define('PVE.homelab.PortForwardingPanel', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabPortForwarding',

    title: gettext('Port Forwarding / NAT'),
    layout: { type: 'vbox', align: 'stretch' },
    scrollable: 'y', // tables keep their minimum height, the tab scrolls when they do not fit

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            var me = this;
            me.load();
            PVE.homelab.safeCheckPending(PVE.homelab.getNode(view), function() { me.load(); });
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
            Proxmox.Utils.API2Request({
                url: me.api('nat-status'),
                method: 'GET',
                success: function(response) {
                    var d = response.result.data;
                    me.status = d;
                    view.down('#fwdGrid').getStore().loadData(d.forwards || []);
                    view.down('#masqGrid').getStore().loadData(d.masquerade || []);
                    view.down('#o2oGrid').getStore().loadData(d.onetoone || []);
                    view.down('#routeGrid').getStore().loadData(d.routes || []);
                    var ext = view.down('#extGrid');
                    ext.getStore().loadData(d.external || []);
                    ext.setHidden(!(d.external || []).length);
                    var extRoutes = view.down('#extRouteGrid');
                    extRoutes.getStore().loadData(d.external_routes || []);
                    extRoutes.setHidden(!(d.external_routes || []).length);
                    me.renderStatus(d);
                    me.loadGuestMap();
                },
                failure: function(response) {
                    view.down('#statusContent').setHtml(PVE.homelab.hint(PVE.homelab.errText(response), 'error'));
                },
            });
        },

        renderStatus: function(d) {
            var html = ['<div style="display: flex; gap: 12px; flex-wrap: wrap;">'];
            var active = (d.forwards || []).length || (d.masquerade || []).length || (d.onetoone || []).length || (d.routes || []).length;
            html.push(PVE.homelab.card(gettext('NAT rules'),
                active ? (d.applied ? gettext('active') : gettext('not loaded!')) : gettext('none'),
                'fa-random', active ? (d.applied ? '#27ae60' : '#e74c3c') : '#999'));
            html.push(PVE.homelab.card('IP forwarding', d.ip_forward ? gettext('on') : gettext('off'),
                'fa-exchange', d.ip_forward ? '#27ae60' : '#e67e22'));
            html.push(PVE.homelab.card('Hairpin NAT', d.hairpin ? gettext('on') : gettext('off'),
                'fa-retweet', d.hairpin ? '#27ae60' : '#999'));
            html.push(PVE.homelab.card(gettext('IPv6 forwarding'),
                d.ipv6_forward_active ? gettext('on') : gettext('off'),
                'fa-globe', d.ipv6_forward_active ? '#27ae60' : '#999'));
            (d.interfaces || []).forEach(function(i) {
                html.push(PVE.homelab.card(i.name + (i.default_route ? ' (' + gettext('default route') + ')' : ''),
                    (i.ips || []).join(', '), 'fa-sitemap', '#3498db'));
            });
            html.push('</div>');
            if (!d.nft_installed) {
                html.push(PVE.homelab.hint(gettext('nftables is not installed: apt install nftables'), 'error'));
            } else if (active && !d.applied) {
                html.push(PVE.homelab.hint(gettext('Rules are configured but not loaded. Check: systemctl status pve-homelab-nat'), 'error'));
            }
            if ((d.external || []).length) {
                html.push(PVE.homelab.hint(Ext.String.format(gettext('{0} port forward(s) outside this plugin found (iptables or other nftables tables, e.g. post-up lines in /etc/network/interfaces). They stay untouched; do not forward the same port here as well.'), d.external.length), 'warn'));
            }
            if (d.external_routes_error) {
                html.push(PVE.homelab.hint(gettext('Could not read the routes of the host') + ': ' + Ext.htmlEncode(d.external_routes_error), 'warn'));
            }
            if ((d.external_errors || []).length) {
                html.push(PVE.homelab.hint(gettext('Could not read all external NAT rules') + ': ' + d.external_errors.join('; '), 'warn'));
            }
            html.push(PVE.homelab.hint(gettext('Forwarded ports bypass the host firewall (they are routed to the guest). Protect the guest itself, e.g. with the guest firewall.'), 'info'));
            this.getView().down('#statusContent').setHtml(html.join(''));
        },

        // Maps guest addresses to guests (from guest-ips, filtered by VM.Audit), so the tables can show
        // which guest a target IP belongs to. Display only - the rules themselves store just the IP.
        loadGuestMap: function(force) {
            var me = this;
            var view = me.getView();
            if (!force && me.guestMapTime && Date.now() - me.guestMapTime < 60000) {
                me.refreshGuestColumns();
                return;
            }
            Proxmox.Utils.API2Request({
                url: me.api('guest-ips'),
                method: 'GET',
                timeout: 60000,
                success: function(response) {
                    if (view.destroyed) { return; }
                    var map = {};
                    (response.result.data || []).forEach(function(g) {
                        (g.ips || []).forEach(function(i) {
                            var ip = String(i.ip || '').replace(/\/\d+$/, '');
                            if (!ip) { return; }
                            map[ip] = map[ip] || [];
                            if (!map[ip].some(function(x) { return x.vmid === g.vmid; })) {
                                map[ip].push({ vmid: g.vmid, name: g.name, type: g.type, running: g.running });
                            }
                        });
                    });
                    view.guestMap = map;
                    me.guestMapTime = Date.now();
                    me.refreshGuestColumns();
                },
                failure: function() {
                    if (view.destroyed) { return; }
                    view.guestMap = view.guestMap || {};
                    me.refreshGuestColumns();
                },
            });
        },

        refreshGuestColumns: function() {
            var view = this.getView();
            ['#fwdGrid', '#o2oGrid', '#routeGrid'].forEach(function(id) {
                var g = view.down(id);
                if (g && g.getView().rendered) { g.getView().refresh(); }
            });
        },

        ifaceItems: function() {
            var list = ((this.status || {}).interfaces || []).map(function(i) { return [i.name, i.name + ' (' + (i.ips || []).join(', ') + ')']; });
            var def = ((this.status || {}).interfaces || []).find(function(i) { return i.default_route; });
            return { items: list.length ? list : [['vmbr0', 'vmbr0']], def: def ? def.name : (list.length ? list[0][0] : 'vmbr0') };
        },

        // Fills the guest picker of the "Add port forward" dialog from guest-ips (read-only helper,
        // the Guest IP field stays editable for manual entry).
        loadGuestPicker: function(combo) {
            var me = this;
            me.guestUplink = (((me.status || {}).interfaces || []).find(function(i) { return i.default_route; }) || {}).name || '';
            Proxmox.Utils.API2Request({
                url: me.api('guest-ips'),
                method: 'GET',
                timeout: 60000,
                success: function(response) {
                    if (combo.destroyed) { return; }
                    var list = (response.result.data || []).filter(function(g) { return (g.ips || []).length; });
                    var icons = { qemu: 'fa-desktop', lxc: 'fa-cube' };
                    combo.getStore().loadData(list.map(function(g) {
                        return {
                            vmid: g.vmid,
                            label: g.vmid + ' - ' + g.name + ' (' + g.type.toUpperCase() +
                                (g.running ? '' : ', ' + gettext('stopped')) + ')',
                            icon: icons[g.type] || 'fa-question',
                            ips: g.ips,
                        };
                    }));
                    combo.setEmptyText(list.length ? gettext('Select a guest (optional)') : gettext('No guests with a known IPv4 address'));
                    combo.setDisabled(!list.length);
                },
                failure: function(response) {
                    if (combo.destroyed) { return; }
                    combo.setEmptyText(gettext('Guest list unavailable - enter the IP manually'));
                },
            });
        },

        onGuestPicked: function(combo, rec) {
            var me = this;
            var form = combo.up('form');
            var ipCombo = form.down('#ipPick');
            var uplink = me.guestUplink || '';
            // prefer addresses on private bridges (not the uplink), then keep the API order
            var ips = (rec.get('ips') || []).slice().sort(function(a, b) {
                return (a.bridge === uplink ? 1 : 0) - (b.bridge === uplink ? 1 : 0);
            });
            ipCombo.getStore().loadData(ips.map(function(i) {
                return {
                    ip: i.ip,
                    label: i.ip + ' (' + [i.net, i.bridge, i.source === 'live' ? gettext('live') : gettext('config')].filter(Boolean).join(', ') + ')',
                };
            }));
            ipCombo.setDisabled(!ips.length);
            if (ips.length) {
                ipCombo.setValue(ips[0].ip);
                form.down('[name=to_ip]').setValue(ips[0].ip);
            }
        },

        onAddForward: function() {
            var me = this;
            var ifs = me.ifaceItems();
            var presets = ((me.status || {}).presets || []).map(function(p) { return [p.id, p.name]; });
            PVE.homelab.formWindow(gettext('Add port forward'), 620, [
                {
                    xtype: 'proxmoxKVComboBox', name: 'preset', fieldLabel: gettext('Preset'), value: '__none__',
                    comboItems: [['__none__', gettext('none (enter ports)')]].concat(presets),
                    listeners: {
                        change: function(f, v) {
                            var form = f.up('form');
                            ['proto', 'dport', 'to_port'].forEach(function(n) {
                                var fld = form.down('[name=' + n + ']');
                                fld.setDisabled(v !== '__none__');
                            });
                        },
                    },
                },
                { xtype: 'proxmoxKVComboBox', name: 'iface', fieldLabel: gettext('Incoming interface'), comboItems: ifs.items, value: ifs.def, editable: true, allowBlank: false },
                { xtype: 'proxmoxKVComboBox', name: 'proto', fieldLabel: gettext('Protocol'), value: 'tcp', comboItems: [['tcp', 'TCP'], ['udp', 'UDP'], ['both', 'TCP + UDP']] },
                { xtype: 'textfield', name: 'dport', fieldLabel: gettext('Public port'), allowBlank: false, emptyText: '8080 or 60000-60010', regex: /^\d{1,5}([-:]\d{1,5})?$/ },
                {
                    xtype: 'combobox', itemId: 'guestPick', fieldLabel: gettext('Guest'), submitValue: false,
                    editable: false, queryMode: 'local', valueField: 'vmid', displayField: 'label',
                    emptyText: gettext('Loading guests...'), disabled: true,
                    store: { fields: ['vmid', 'label', 'icon', 'ips'], data: [] },
                    tpl: Ext.create('Ext.XTemplate',
                        '<tpl for="."><div class="x-boundlist-item"><i class="fa {icon}"></i> {label:htmlEncode}</div></tpl>'),
                    listeners: {
                        afterrender: function(f) { me.loadGuestPicker(f); },
                        select: function(f, rec) { me.onGuestPicked(f, rec); },
                    },
                },
                {
                    xtype: 'combobox', itemId: 'ipPick', fieldLabel: gettext('Guest address'), submitValue: false,
                    editable: false, queryMode: 'local', valueField: 'ip', displayField: 'label',
                    emptyText: gettext('Select a guest first'), disabled: true,
                    store: { fields: ['ip', 'label'], data: [] },
                    listeners: {
                        select: function(f, rec) { f.up('form').down('[name=to_ip]').setValue(rec.get('ip')); },
                    },
                },
                { xtype: 'textfield', name: 'to_ip', fieldLabel: gettext('Guest IP'), allowBlank: false, emptyText: '10.10.10.2', vtype: 'IPAddress' },
                { xtype: 'proxmoxintegerfield', name: 'to_port', fieldLabel: gettext('Guest port'), minValue: 1, maxValue: 65535, emptyText: gettext('same as public port') },
                { xtype: 'textfield', name: 'comment', fieldLabel: gettext('Comment'), maxLength: 64, regex: /^[A-Za-z0-9 _.,:()/+-]*$/ },
            ].concat(me.sourcesField('')), gettext('Add'), function(values, win) {
                if (values.preset === '__none__') {
                    delete values.preset;
                } else {
                    delete values.proto;
                    delete values.dport;
                    delete values.to_port;
                }
                me.previewForward(values, win);
            });
        },

        // dry run first; forwards on the uplink get a preview and an automatic rollback
        previewForward: function(values, win) {
            var me = this;
            win.mask(gettext('Please wait...'));
            Proxmox.Utils.API2Request({
                url: me.api('nat-forward'),
                method: 'POST',
                params: Ext.apply({ preview: 1 }, values),
                failure: function(r) {
                    win.unmask();
                    Ext.Msg.alert(gettext('Error'), r.htmlStatus);
                },
                success: function(r) {
                    var d = r.result.data || {};
                    var critical = d.critical || [];
                    var external = d.external || [];
                    if (!d.uplink && !critical.length && !external.length) {
                        win.unmask();
                        PVE.homelab.request({
                            url: me.api('nat-forward'),
                            params: values,
                            win: win,
                            success: function(data) {
                                me.setStatus(PVE.homelab.resultHtml(true, data.message));
                                me.load();
                            },
                        });
                        return;
                    }
                    win.close();
                    var warnings = [];
                    if (critical.length) {
                        warnings.push(Ext.String.format(gettext('This forwards management ports of the host to a guest: {0}. You would lose this access via {1}.'), critical.join(', '), values.iface));
                    }
                    if (external.length) {
                        warnings.push(Ext.String.format(gettext('The port is already forwarded by a rule outside this plugin: {0}. Only one of the rules takes effect and which one is not predictable. Better remove the other rule first (e.g. the post-up line in /etc/network/interfaces).'), external.join('; ')));
                    }
                    if (d.uplink && !critical.length) {
                        warnings.push(gettext('After applying you have 60 seconds to confirm that the host is still reachable; otherwise the rule is removed automatically.'));
                    }
                    var forceLabel = critical.length
                        ? gettext('I know what I am doing: forward these ports anyway')
                        : external.length ? gettext('Add the forward anyway (the external rule stays)') : undefined;
                    PVE.homelab.previewWindow({
                        title: d.uplink ? gettext('Port forward on the uplink: preview') : gettext('Port forward: preview'),
                        intro: d.uplink
                            ? Ext.String.format(gettext('{0} carries the default route (and usually the access to this host). These nftables rules will be added:'), values.iface)
                            : gettext('These nftables rules will be added:'),
                        lines: d.rules || [],
                        warning: warnings.join(' '),
                        warnLevel: critical.length ? 'error' : external.length ? 'warn' : 'info',
                        forceLabel: forceLabel,
                        onApply: function(pwin, force) {
                            var extra = {};
                            if (force && critical.length) {
                                extra.force = 1;
                            }
                            if (force && external.length) {
                                extra.ignore_external = 1;
                            }
                            if (!d.uplink) {
                                // not on the uplink: applied directly, no automatic rollback
                                PVE.homelab.request({
                                    url: me.api('nat-forward'),
                                    params: Ext.apply(extra, values),
                                    win: pwin,
                                    success: function(data) {
                                        me.setStatus(PVE.homelab.resultHtml(true, data.message));
                                        me.load();
                                    },
                                });
                                return;
                            }
                            Ext.Msg.confirm(gettext('Add port forward'),
                                gettext('Apply the port forward now? It is removed automatically unless you confirm within 60 seconds.'),
                                function(btn) {
                                    if (btn !== 'yes') {
                                        return;
                                    }
                                    var params = Ext.apply(Ext.apply({ rollback: 60 }, extra), values);
                                    PVE.homelab.request({
                                        url: me.api('nat-forward'),
                                        params: params,
                                        win: pwin,
                                        success: function(data) {
                                            me.setStatus(PVE.homelab.resultHtml(true, data.message));
                                            me.load();
                                            PVE.homelab.safeConfirm(data.rollback, {
                                                title: gettext('Keep the port forward?'),
                                                text: data.message,
                                                onDone: function(result) {
                                                    if (result !== 'kept') {
                                                        me.setStatus(PVE.homelab.resultHtml(false, gettext('Port forward reverted.')));
                                                    }
                                                    me.load();
                                                },
                                            });
                                        },
                                    });
                                });
                        },
                    });
                },
            });
        },

        // allowed source addresses of an existing forward (PUT nat-forward)
        onEditSources: function() {
            var me = this;
            var rec = me.getView().down('#fwdGrid').getSelection()[0];
            if (!rec) { return; }
            PVE.homelab.formWindow(Ext.String.format(gettext('Allowed sources for {0}/{1} -> {2}'),
                Ext.htmlEncode(rec.data.dport), rec.data.proto, Ext.htmlEncode(rec.data.to_ip)), 620,
                me.sourcesField((rec.data.sources || []).join('\n')),
            gettext('Save'), function(values, win) {
                PVE.homelab.request({
                    url: me.api('nat-forward'),
                    method: 'PUT',
                    params: { id: rec.data.id, sources: values.sources || '' },
                    win: win,
                    success: function(data) {
                        me.setStatus(PVE.homelab.resultHtml(true, data.message));
                        me.load();
                    },
                });
            });
        },

        sourcesField: function(value) {
            return [
                PVE.homelab.addressField({
                    name: 'sources', fieldLabel: gettext('Only from'), ipv4Only: true, value: value,
                    emptyText: gettext('empty = from everywhere') + '\n203.0.113.10\n198.51.100.0/24',
                }),
                {
                    xtype: 'component', margin: '0 0 10 155', style: 'color: #888; font-size: 0.9em;',
                    html: gettext('IPv4 addresses or networks, one per line. Other senders are not forwarded (they reach the host itself on that port). Guests using the public IP (hairpin NAT) are not restricted. With a dynamic IP from your provider the rule stops working at the next change.'),
                },
            ];
        },

        onDeleteForward: function() {
            var me = this;
            var rec = me.getView().down('#fwdGrid').getSelection()[0];
            if (!rec) { return; }
            Ext.Msg.confirm(gettext('Delete port forward'),
                Ext.String.format(gettext('Delete forward {0}/{1} -> {2}?'), Ext.htmlEncode(rec.data.dport), rec.data.proto, Ext.htmlEncode(rec.data.to_ip)),
                function(btn) {
                    if (btn !== 'yes') { return; }
                    PVE.homelab.request({
                        url: me.api('nat-forward'),
                        method: 'DELETE',
                        params: { id: rec.data.id },
                        success: function(data) {
                            me.setStatus(PVE.homelab.resultHtml(true, data.message));
                            me.load();
                        },
                    });
                });
        },

        // 1:1 NAT: an additional public IPv4 goes completely to one guest (preview, then rollback on the uplink)
        onAddOneToOne: function() {
            var me = this;
            var ifs = me.ifaceItems();
            PVE.homelab.formWindow(gettext('Add 1:1 NAT (additional public IP)'), 620, [
                {
                    xtype: 'component',
                    html: '<div style="color: #888; margin-bottom: 10px;">' +
                        gettext('All traffic to the additional address goes to the guest (all ports), and the guest\'s outgoing traffic leaves with this address. The guest keeps its private IP. Your provider must route the address to this host (e.g. Hetzner: additional IP without a separate MAC). Do not add the address to the host\'s network configuration.') +
                        '</div>',
                },
                { xtype: 'proxmoxKVComboBox', name: 'iface', fieldLabel: gettext('Incoming interface'), comboItems: ifs.items, value: ifs.def, editable: true, allowBlank: false },
                { xtype: 'textfield', name: 'public_ip', fieldLabel: gettext('Additional public IP'), allowBlank: false, emptyText: '203.0.113.20', vtype: 'IPAddress' },
                {
                    xtype: 'combobox', itemId: 'guestPick', fieldLabel: gettext('Guest'), submitValue: false,
                    editable: false, queryMode: 'local', valueField: 'vmid', displayField: 'label',
                    emptyText: gettext('Loading guests...'), disabled: true,
                    store: { fields: ['vmid', 'label', 'icon', 'ips'], data: [] },
                    tpl: Ext.create('Ext.XTemplate',
                        '<tpl for="."><div class="x-boundlist-item"><i class="fa {icon}"></i> {label:htmlEncode}</div></tpl>'),
                    listeners: {
                        afterrender: function(f) { me.loadGuestPicker(f); },
                        select: function(f, rec) { me.onGuestPicked(f, rec); },
                    },
                },
                {
                    xtype: 'combobox', itemId: 'ipPick', fieldLabel: gettext('Guest address'), submitValue: false,
                    editable: false, queryMode: 'local', valueField: 'ip', displayField: 'label',
                    emptyText: gettext('Select a guest first'), disabled: true,
                    store: { fields: ['ip', 'label'], data: [] },
                    listeners: {
                        select: function(f, rec) { f.up('form').down('[name=to_ip]').setValue(rec.get('ip')); },
                    },
                },
                { xtype: 'textfield', name: 'to_ip', fieldLabel: gettext('Guest IP (private)'), allowBlank: false, emptyText: '10.10.10.2', vtype: 'IPAddress' },
                { xtype: 'textfield', name: 'comment', fieldLabel: gettext('Comment'), maxLength: 64, regex: /^[A-Za-z0-9 _.,:()/+-]*$/ },
            ], gettext('Preview'), function(values, win) {
                win.mask(gettext('Please wait...'));
                Proxmox.Utils.API2Request({
                    url: me.api('nat-onetoone'),
                    method: 'POST',
                    params: Ext.apply({ preview: 1 }, values),
                    failure: function(r) {
                        win.unmask();
                        Ext.Msg.alert(gettext('Error'), r.htmlStatus);
                    },
                    success: function(r) {
                        win.close();
                        me.previewOneToOne(values, r.result.data || {});
                    },
                });
            });
        },

        previewOneToOne: function(values, d) {
            var me = this;
            var local = d.local || [];
            var external = d.external || [];
            var routes = d.external_routes || [];
            var ignorable = external.length || routes.length;
            var warnings = [];
            var level = 'info';
            if (local.length) {
                level = 'error';
                warnings.push(Ext.String.format(gettext('{0} is also configured on the host ({1}): all its ports, also SSH and the GUI on this address, would go to the guest.'), values.public_ip, local.join(', ')));
            }
            if (external.length) {
                level = level === 'error' ? level : 'warn';
                warnings.push(Ext.String.format(gettext('DNAT rules outside this plugin exist on {0}: {1}. They may catch traffic to the additional address.'), values.iface, external.join('; ')));
            }
            if (routes.length) {
                level = level === 'error' ? level : 'warn';
                warnings.push(Ext.String.format(gettext('{0} is already routed outside this plugin: {1}. The 1:1 NAT would take the traffic away from that route. Better remove the route first (e.g. the up line in /etc/network/interfaces).'), values.public_ip, routes.join('; ')));
            }
            warnings.push(gettext('The guest is reachable from the internet on all ports: protect it, e.g. with the Proxmox VE firewall on its network device.'));
            if (!d.hairpin) {
                warnings.push(gettext('Other guests reach it via the additional address only with hairpin NAT (Options).'));
            }
            if (d.uplink) {
                warnings.push(gettext('After applying you have 60 seconds to confirm that the host is still reachable; otherwise the entry is removed automatically.'));
            }
            PVE.homelab.previewWindow({
                title: gettext('1:1 NAT: preview'),
                intro: gettext('These nftables rules will be added:'),
                lines: d.rules || [],
                warning: warnings.join(' '),
                warnLevel: level,
                forceLabel: local.length ? gettext('I know what I am doing: map this host address anyway')
                    : ignorable ? gettext('Add it anyway (the external rules and routes stay)') : undefined,
                onApply: function(pwin, force) {
                    var extra = {};
                    if (force && local.length) { extra.force = 1; }
                    if (force && ignorable) { extra.ignore_external = 1; }
                    if (d.uplink) { extra.rollback = 60; }
                    PVE.homelab.request({
                        url: me.api('nat-onetoone'),
                        params: Ext.apply(extra, values),
                        win: pwin,
                        success: function(data) {
                            me.setStatus(PVE.homelab.resultHtml(true, data.message));
                            me.load();
                            if (data.rollback) {
                                PVE.homelab.safeConfirm(data.rollback, {
                                    title: gettext('Keep the 1:1 NAT?'),
                                    text: data.message,
                                    onDone: function(result) {
                                        if (result !== 'kept') {
                                            me.setStatus(PVE.homelab.resultHtml(false, gettext('1:1 NAT reverted.')));
                                        }
                                        me.load();
                                    },
                                });
                            }
                        },
                    });
                },
            });
        },

        onDeleteOneToOne: function() {
            var me = this;
            var rec = me.getView().down('#o2oGrid').getSelection()[0];
            if (!rec) { return; }
            Ext.Msg.confirm(gettext('Delete 1:1 NAT'),
                Ext.String.format(gettext('Remove {0} <-> {1}? The guest is no longer reachable via this address and goes out via the normal masquerading again.'),
                    Ext.htmlEncode(rec.data.public_ip), Ext.htmlEncode(rec.data.to_ip)),
                function(btn) {
                    if (btn !== 'yes') { return; }
                    PVE.homelab.request({
                        url: me.api('nat-onetoone'),
                        method: 'DELETE',
                        params: { id: rec.data.id },
                        success: function(data) {
                            me.setStatus(PVE.homelab.resultHtml(true, data.message));
                            me.load();
                        },
                    });
                });
        },

        // Routed public addresses: host route of an additional IPv4/network to a private bridge
        onAddRoute: function() {
            var me = this;
            var bridges = ((me.status || {}).interfaces || [])
                .filter(function(i) { return !i.default_route && /^vmbr/.test(i.name); })
                .map(function(i) { return [i.name, i.name + ' (' + (i.ips || []).join(', ') + ')']; });
            PVE.homelab.formWindow(gettext('Add routed public address'), 620, [
                {
                    xtype: 'component',
                    html: '<div style="color: #888; margin-bottom: 10px;">' +
                        gettext('The host routes the additional address (or network) to a bridge. A guest there uses the public address directly, without NAT: it sees its real address, and all its ports are reachable from the internet. Your provider must route the address to this host (e.g. Hetzner: additional IP or subnet without a separate MAC). Do not add the address to the host\'s network configuration.') +
                        '</div>',
                },
                { xtype: 'textfield', name: 'cidr', fieldLabel: gettext('Address or network'), allowBlank: false, emptyText: '203.0.113.20 or 203.0.113.16/29', regex: /^\d{1,3}(\.\d{1,3}){3}(\/\d{1,2})?$/ },
                { xtype: 'proxmoxKVComboBox', name: 'dev', fieldLabel: gettext('Bridge of the guests'), comboItems: bridges.length ? bridges : [['vmbr1', 'vmbr1']], value: bridges.length ? bridges[0][0] : 'vmbr1', editable: true, allowBlank: false },
                { xtype: 'textfield', name: 'comment', fieldLabel: gettext('Comment'), maxLength: 64, regex: /^[A-Za-z0-9 _.,:()/+-]*$/ },
            ], gettext('Preview'), function(values, win) {
                win.mask(gettext('Please wait...'));
                Proxmox.Utils.API2Request({
                    url: me.api('nat-route'),
                    method: 'POST',
                    params: Ext.apply({ preview: 1 }, values),
                    failure: function(r) {
                        win.unmask();
                        Ext.Msg.alert(gettext('Error'), r.htmlStatus);
                    },
                    success: function(r) {
                        win.close();
                        me.previewRoute(values, r.result.data || {});
                    },
                });
            });
        },

        previewRoute: function(values, d) {
            var me = this;
            PVE.homelab.previewWindow({
                title: gettext('Routed address: preview'),
                intro: gettext('This route will be set (also after a reboot):'),
                lines: (d.commands || []).concat(['', gettext('Guest settings:') + ' ' + (d.guest || '')]),
                warning: gettext('The guest is reachable from the internet on all ports: protect it, e.g. with the Proxmox VE firewall on its network device. The gateway is outside the guest\'s /32: Proxmox VE containers handle that; in a VM add the gateway as an on-link route.') + ' ' +
                    gettext('After applying you have 60 seconds to confirm that the host is still reachable; otherwise the route is removed automatically.'),
                warnLevel: 'warn',
                onApply: function(pwin) {
                    PVE.homelab.request({
                        url: me.api('nat-route'),
                        params: Ext.apply({ rollback: 60 }, values),
                        win: pwin,
                        success: function(data) {
                            me.setStatus(PVE.homelab.resultHtml(true, data.message + ' ' + gettext('Guest settings:') + ' ' + (data.guest || '')));
                            me.load();
                            if (data.rollback) {
                                PVE.homelab.safeConfirm(data.rollback, {
                                    title: gettext('Keep the route?'),
                                    text: data.message,
                                    onDone: function(result) {
                                        if (result !== 'kept') {
                                            me.setStatus(PVE.homelab.resultHtml(false, gettext('Route reverted.')));
                                        }
                                        me.load();
                                    },
                                });
                            }
                        },
                    });
                },
            });
        },

        onDeleteRoute: function() {
            var me = this;
            var rec = me.getView().down('#routeGrid').getSelection()[0];
            if (!rec) { return; }
            Ext.Msg.confirm(gettext('Delete route'),
                Ext.String.format(gettext('Remove the route of {0} to {1}? Guests using these addresses are no longer reachable.'),
                    Ext.htmlEncode(rec.data.cidr), Ext.htmlEncode(rec.data.dev)),
                function(btn) {
                    if (btn !== 'yes') { return; }
                    PVE.homelab.request({
                        url: me.api('nat-route'),
                        method: 'DELETE',
                        params: { id: rec.data.id },
                        success: function(data) {
                            me.setStatus(PVE.homelab.resultHtml(true, data.message));
                            me.load();
                        },
                    });
                });
        },

        onAddMasq: function() {
            var me = this;
            var ifs = me.ifaceItems();
            PVE.homelab.formWindow(gettext('Add masquerading'), 520, [
                {
                    xtype: 'component',
                    html: '<div style="color: #888; margin-bottom: 10px;">' +
                        gettext('Guests in the private network reach the internet through the outgoing interface (source NAT). The private bridge (e.g. vmbr1 with 10.10.10.1/24) must already exist under System → Network.') +
                        '</div>',
                },
                { xtype: 'textfield', name: 'source', fieldLabel: gettext('Private network'), allowBlank: false, emptyText: '10.10.10.0/24', vtype: 'IPCIDRAddress' },
                { xtype: 'proxmoxKVComboBox', name: 'oif', fieldLabel: gettext('Outgoing interface'), comboItems: ifs.items, value: ifs.def, editable: true, allowBlank: false },
                { xtype: 'textfield', name: 'comment', fieldLabel: gettext('Comment'), maxLength: 64, regex: /^[A-Za-z0-9 _.,:()/+-]*$/ },
            ], gettext('Add'), function(values, win) {
                PVE.homelab.request({
                    url: me.api('nat-masquerade'),
                    params: values,
                    win: win,
                    success: function(data) {
                        me.setStatus(PVE.homelab.resultHtml(true, data.message));
                        me.load();
                    },
                });
            });
        },

        onDeleteMasq: function() {
            var me = this;
            var rec = me.getView().down('#masqGrid').getSelection()[0];
            if (!rec) { return; }
            Ext.Msg.confirm(gettext('Delete masquerading'),
                Ext.String.format(gettext('Stop masquerading {0} via {1}? Guests in that network lose internet access.'), Ext.htmlEncode(rec.data.source), Ext.htmlEncode(rec.data.oif)),
                function(btn) {
                    if (btn !== 'yes') { return; }
                    PVE.homelab.request({
                        url: me.api('nat-masquerade'),
                        method: 'DELETE',
                        params: { id: rec.data.id },
                        success: function(data) {
                            me.setStatus(PVE.homelab.resultHtml(true, data.message));
                            me.load();
                        },
                    });
                });
        },

        onOptions: function() {
            var me = this;
            var st = me.status || {};
            var ifs = me.ifaceItems();
            var uplinks = [['', gettext('none')]].concat(ifs.items);
            PVE.homelab.formWindow(gettext('NAT options'), 560, [
                {
                    xtype: 'proxmoxcheckbox', name: 'hairpin', fieldLabel: 'Hairpin NAT', inputValue: 1, uncheckedValue: 0,
                    checked: !!st.hairpin,
                    boxLabel: gettext('guests reach port forwards via the public IP'),
                },
                {
                    xtype: 'component',
                    html: '<div style="color: #888; margin: 0 0 12px 155px;">' +
                        gettext('Needs a masquerade rule for the guest network. The public IPs are read when the rules are applied; after an IP change, save the options again.') +
                        '</div>',
                },
                {
                    xtype: 'proxmoxcheckbox', name: 'ipv6_forward', fieldLabel: gettext('IPv6 forwarding'), inputValue: 1, uncheckedValue: 0,
                    checked: !!st.ipv6_forward,
                    boxLabel: gettext('route IPv6 to guests (no NAT)'),
                },
                {
                    xtype: 'proxmoxKVComboBox', name: 'ipv6_uplink', fieldLabel: gettext('IPv6 uplink'), comboItems: uplinks,
                    value: st.ipv6_uplink || ifs.def || '', editable: true, deleteEmpty: false,
                },
                {
                    xtype: 'component',
                    html: '<div style="color: #888; margin: 0 0 0 155px;">' +
                        gettext('The uplink gets accept_ra=2, so it keeps its IPv6 address from router advertisements. Guests need addresses from a routed IPv6 subnet (e.g. a /64 of the provider routed to the host).') +
                        '</div>',
                },
            ], gettext('Save'), function(values, win) {
                values.ipv6_uplink = win.down('[name=ipv6_uplink]').getValue() || '';
                PVE.homelab.request({
                    url: me.api('nat-options'),
                    params: values,
                    win: win,
                    success: function(data) {
                        me.setStatus(PVE.homelab.resultHtml(true, data.message));
                        me.load();
                    },
                });
            });
        },

        onRefresh: function() {
            this.setStatus('');
            this.guestMapTime = 0; // also look up the guests again
            this.load();
        },
    },

    tbar: [
        { text: gettext('Options'), iconCls: 'fa fa-sliders', handler: 'onOptions' },
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
    ],

    items: [
        {
            xtype: 'component',
            itemId: 'statusContent',
            padding: '10 15',
            html: '<i class="fa fa-spinner fa-spin"></i> ' + gettext('Loading...'),
        },
        {
            xtype: 'grid',
            itemId: 'fwdGrid',
            title: gettext('Port forwards'),
            flex: 2,
            minHeight: 200,
            emptyText: gettext('No port forwards.'),
            viewConfig: { deferEmptyText: false },
            store: { fields: ['id', 'iface', 'proto', 'dport', 'to_ip', 'to_port', 'comment', 'enabled', 'sources'], data: [] },
            tbar: [
                { text: gettext('Add'), iconCls: 'fa fa-plus', handler: 'onAddForward' },
                { text: gettext('Allowed sources'), iconCls: 'fa fa-filter', itemId: 'fwdSrc', disabled: true, handler: 'onEditSources' },
                { text: gettext('Delete'), iconCls: 'fa fa-trash-o', itemId: 'fwdDel', disabled: true, handler: 'onDeleteForward' },
            ],
            listeners: {
                selectionchange: function(sm, sel) {
                    this.down('#fwdDel').setDisabled(!sel.length);
                    this.down('#fwdSrc').setDisabled(!sel.length);
                },
            },
            columns: [
                { text: gettext('Interface'), dataIndex: 'iface', width: 110, renderer: Ext.htmlEncode },
                { text: gettext('Protocol'), dataIndex: 'proto', width: 90, renderer: function(v) { return v === 'both' ? 'TCP+UDP' : Ext.htmlEncode(String(v).toUpperCase()); } },
                { text: gettext('Public port'), dataIndex: 'dport', width: 120, renderer: Ext.htmlEncode },
                {
                    text: gettext('Target'), dataIndex: 'to_ip', width: 170,
                    renderer: function(v, m, r) { return Ext.htmlEncode(v + ':' + (r.data.to_port || r.data.dport)); },
                },
                { text: gettext('Guest'), dataIndex: 'to_ip', flex: 1, renderer: function(v, m, r, ri, ci, st, gv) { return PVE.homelab.guestLabel(gv, v); } },
                {
                    text: gettext('From'), dataIndex: 'sources', flex: 1,
                    renderer: function(v) {
                        return v && v.length
                            ? '<i class="fa fa-filter"></i> ' + Ext.htmlEncode(v.join(', '))
                            : '<span style="color: #999;">' + gettext('everywhere') + '</span>';
                    },
                },
                { text: gettext('Comment'), dataIndex: 'comment', flex: 1, renderer: Ext.htmlEncode },
            ],
        },
        {
            xtype: 'grid',
            itemId: 'o2oGrid',
            title: gettext('1:1 NAT (additional public IPs)'),
            minHeight: 110,
            maxHeight: 220,
            scrollable: true,
            emptyText: gettext('No additional public IPs. An additional IPv4 from your provider can go completely to one guest.'),
            viewConfig: { deferEmptyText: false },
            store: { fields: ['id', 'iface', 'public_ip', 'to_ip', 'comment'], data: [] },
            tbar: [
                { text: gettext('Add'), iconCls: 'fa fa-plus', handler: 'onAddOneToOne' },
                { text: gettext('Delete'), iconCls: 'fa fa-trash-o', itemId: 'o2oDel', disabled: true, handler: 'onDeleteOneToOne' },
            ],
            listeners: {
                selectionchange: function(sm, sel) { this.down('#o2oDel').setDisabled(!sel.length); },
            },
            columns: [
                { text: gettext('Interface'), dataIndex: 'iface', width: 110, renderer: Ext.htmlEncode },
                { text: gettext('Public IP'), dataIndex: 'public_ip', width: 160, renderer: Ext.htmlEncode },
                { text: gettext('Guest IP'), dataIndex: 'to_ip', width: 140, renderer: Ext.htmlEncode },
                { text: gettext('Guest'), dataIndex: 'to_ip', width: 200, renderer: function(v, m, r, ri, ci, st, gv) { return PVE.homelab.guestLabel(gv, v); } },
                { text: gettext('Comment'), dataIndex: 'comment', flex: 1, renderer: Ext.htmlEncode },
            ],
        },
        {
            xtype: 'grid',
            itemId: 'routeGrid',
            title: gettext('Routed public addresses (no NAT)'),
            minHeight: 110,
            maxHeight: 220,
            scrollable: true,
            emptyText: gettext('No routed addresses. An additional IPv4 or subnet from your provider can be used directly by guests on a private bridge.'),
            viewConfig: { deferEmptyText: false },
            store: { fields: ['id', 'cidr', 'dev', 'gateway', 'active', 'comment'], data: [] },
            tbar: [
                { text: gettext('Add'), iconCls: 'fa fa-plus', handler: 'onAddRoute' },
                { text: gettext('Delete'), iconCls: 'fa fa-trash-o', itemId: 'routeDel', disabled: true, handler: 'onDeleteRoute' },
            ],
            listeners: {
                selectionchange: function(sm, sel) { this.down('#routeDel').setDisabled(!sel.length); },
            },
            columns: [
                { text: gettext('Address / network'), dataIndex: 'cidr', width: 170, renderer: Ext.htmlEncode },
                { text: gettext('Bridge'), dataIndex: 'dev', width: 90, renderer: Ext.htmlEncode },
                { text: gettext('Guest gateway'), dataIndex: 'gateway', width: 130, renderer: Ext.htmlEncode },
                {
                    text: gettext('Guest'), dataIndex: 'cidr', width: 200,
                    renderer: function(v, md, r, ri, ci, st, gv) {
                        // only single addresses can be matched to one guest
                        var m = /^([\d.]+)(?:\/32)?$/.exec(String(v || ''));
                        return m ? PVE.homelab.guestLabel(gv, m[1]) : '<span style="color: #999;">-</span>';
                    },
                },
                {
                    text: gettext('Route'), dataIndex: 'active', width: 90,
                    renderer: function(v) {
                        return v ? '<span style="color: #2a7;">' + gettext('active') + '</span>'
                            : '<span style="color: #c33;" data-qtip="' + Ext.htmlEncode(gettext('Not set right now - is the bridge up?')) + '">' + gettext('missing') + '</span>';
                    },
                },
                { text: gettext('Comment'), dataIndex: 'comment', flex: 1, renderer: Ext.htmlEncode },
            ],
        },
        {
            xtype: 'grid',
            itemId: 'extGrid',
            title: gettext('Port forwards outside this plugin (read only)'),
            hidden: true,
            maxHeight: 180,
            scrollable: true,
            store: { fields: ['source', 'iface', 'proto', 'dport', 'to', 'rule'], data: [] },
            columns: [
                { text: gettext('Source'), dataIndex: 'source', width: 150, renderer: Ext.htmlEncode },
                { text: gettext('Interface'), dataIndex: 'iface', width: 110, renderer: function(v) { return v ? Ext.htmlEncode(v) : gettext('any'); } },
                { text: gettext('Protocol'), dataIndex: 'proto', width: 90, renderer: function(v) { return v ? Ext.htmlEncode(v === 'both' ? 'TCP+UDP' : String(v).toUpperCase()) : gettext('any'); } },
                { text: gettext('Public port'), dataIndex: 'dport', width: 120, renderer: function(v) { return v ? Ext.htmlEncode(v) : gettext('any'); } },
                { text: gettext('Target'), dataIndex: 'to', width: 160, renderer: Ext.htmlEncode },
                { text: gettext('Rule'), dataIndex: 'rule', flex: 1, renderer: function(v) { return '<span style="font-family: monospace;" data-qtip="' + Ext.htmlEncode(Ext.htmlEncode(v)) + '">' + Ext.htmlEncode(v) + '</span>'; } },
            ],
        },
        {
            xtype: 'grid',
            itemId: 'extRouteGrid',
            title: gettext('Routes outside this plugin (read only)'),
            hidden: true,
            maxHeight: 180,
            scrollable: true,
            store: { fields: ['dst', 'via', 'dev', 'table', 'proto'], data: [] },
            columns: [
                { text: gettext('Address / network'), dataIndex: 'dst', width: 170, renderer: Ext.htmlEncode },
                { text: gettext('Gateway'), dataIndex: 'via', width: 140, renderer: function(v) { return v ? Ext.htmlEncode(v) : '-'; } },
                { text: gettext('Interface'), dataIndex: 'dev', width: 110, renderer: Ext.htmlEncode },
                { text: gettext('Table'), dataIndex: 'table', width: 90, renderer: Ext.htmlEncode },
                {
                    text: gettext('Origin'), dataIndex: 'proto', flex: 1,
                    renderer: function(v) {
                        var hint = { boot: gettext('set at boot, e.g. an up line in /etc/network/interfaces'), static: gettext('added by hand or a tool'), dhcp: gettext('from DHCP') }[v];
                        return Ext.htmlEncode(v || '-') + (hint ? ' (' + Ext.htmlEncode(hint) + ')' : '');
                    },
                },
            ],
        },
        {
            xtype: 'grid',
            itemId: 'masqGrid',
            title: gettext('Masquerading (outgoing NAT)'),
            flex: 1,
            minHeight: 170,
            emptyText: gettext('No masquerading.'),
            viewConfig: { deferEmptyText: false },
            store: { fields: ['id', 'source', 'oif', 'comment'], data: [] },
            tbar: [
                { text: gettext('Add'), iconCls: 'fa fa-plus', handler: 'onAddMasq' },
                { text: gettext('Delete'), iconCls: 'fa fa-trash-o', itemId: 'masqDel', disabled: true, handler: 'onDeleteMasq' },
            ],
            listeners: {
                selectionchange: function(sm, sel) { this.down('#masqDel').setDisabled(!sel.length); },
            },
            columns: [
                { text: gettext('Private network'), dataIndex: 'source', flex: 1, renderer: Ext.htmlEncode },
                { text: gettext('Outgoing interface'), dataIndex: 'oif', width: 160, renderer: Ext.htmlEncode },
                { text: gettext('Comment'), dataIndex: 'comment', flex: 1, renderer: Ext.htmlEncode },
            ],
        },
    ],
});

Ext.define('PVE.homelab.PortForwardingTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabPortForwarding',
            title: gettext('Port Forwarding'),
            iconCls: 'fa fa-random',
            itemId: 'homelab-nat',
        });
    },
});
