/*
 * Hotte Lab Tools for Proxmox VE - Simple Firewall
 *
 * Simplified firewall management for HomeLab users:
 * - One-click presets, for all nodes (cluster.fw) or only this node (host.fw)
 * - Optional source restriction (IP, CIDR or +ipset)
 * - Lockdown: management access only from one network (preview, client IP check,
 *   typed confirmation and automatic rollback after 60 s without "Keep")
 * - Applied presets can be removed again
 * - Visual overview of the firewall state per VM/CT
 *
 * Integrates into: Node -> "Simple Firewall" tab
 * API endpoints used:
 *   GET    /api2/json/nodes/{node}/homelab-tools/firewall-overview
 *   POST   /api2/json/nodes/{node}/homelab-tools/firewall-preset
 *   DELETE /api2/json/nodes/{node}/homelab-tools/firewall-preset
 */

Ext.define('PVE.homelab.SimpleFirewallPanel', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabSimpleFirewall',

    title: gettext('Simple Firewall'),
    scrollable: true,

    layout: {
        type: 'vbox',
        align: 'stretch',
    },

    presetStyle: {
        webserver: ['fa-globe', '#3498db'],
        ssh: ['fa-terminal', '#2ecc71'],
        mail: ['fa-envelope', '#e67e22'],
        dns: ['fa-sitemap', '#9b59b6'],
        database: ['fa-database', '#e74c3c'],
        monitoring: ['fa-line-chart', '#1abc9c'],
        pveaccess: ['fa-lock', '#34495e'],
        cluster: ['fa-server', '#16a085'],
        pbs: ['fa-floppy-o', '#2980b9'],
        ping: ['fa-exchange', '#7f8c8d'],
        wireguard: ['fa-shield', '#8e44ad'],
        lockdown: ['fa-ban', '#c0392b'],
    },

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            var me = this;
            me.loadOverview();
            // a lockdown rollback lives on the node that served the request (the one this GUI talks to)
            PVE.homelab.safeCheckPending(Proxmox.NodeName || PVE.homelab.getNode(view), function() { me.loadOverview(); });
        },

        api: function(path) {
            return PVE.homelab.api(this.getView(), path);
        },

        setStatus: function(html) {
            this.getView().down('#statusBar')?.setHtml(html);
        },

        loadOverview: function() {
            var me = this;
            var view = me.getView();

            view.down('#overviewContent')?.setHtml(
                '<div style="padding: 20px; text-align: center; color: #999;">' +
                '<i class="fa fa-spinner fa-spin fa-2x"></i></div>'
            );

            Proxmox.Utils.API2Request({
                url: me.api('firewall-overview'),
                method: 'GET',
                success: function(response) {
                    me.data = response.result.data;
                    me.renderOverview(me.data);
                },
                failure: function(response) {
                    view.down('#overviewContent')?.setHtml(PVE.homelab.hint(PVE.homelab.errText(response), 'error'));
                },
            });
        },

        presetById: function(id) {
            return ((this.data || {}).presets || []).find(function(p) { return p.id === id; }) || { id: id, name: id };
        },

        renderOverview: function(data) {
            var me = this;
            var view = me.getView();
            var node = PVE.homelab.getNode(view);
            var html = [];

            var dcEnabled = data.datacenter_enabled;
            html.push('<div style="display: flex; gap: 15px; margin-bottom: 15px; flex-wrap: wrap;">');
            html.push(PVE.homelab.card(gettext('Datacenter Firewall'),
                dcEnabled ? gettext('Enabled') : gettext('Disabled - no rules are enforced'), 'fa-globe', dcEnabled ? '#27ae60' : '#e74c3c'));
            html.push(PVE.homelab.card(gettext('Host Firewall') + ' (' + node + ')',
                data.host_enabled ? gettext('Enabled') : gettext('Disabled'), 'fa-server', data.host_enabled ? '#27ae60' : '#e67e22'));
            html.push(PVE.homelab.card(gettext('Input policy'), data.policy_in, 'fa-filter', data.policy_in === 'DROP' ? '#27ae60' : '#e67e22'));
            html.push(PVE.homelab.card(gettext('Management access from'),
                data.management_net || gettext('local network (automatic)'), 'fa-lock', data.management_net ? '#27ae60' : '#3498db'));
            html.push(PVE.homelab.card(gettext('Backend'), data.backend || 'iptables', 'fa-shield', '#3498db'));
            html.push('</div>');

            if (!dcEnabled) {
                html.push(
                    '<div style="background: rgba(231,76,60,0.14); border-left: 4px solid #e74c3c; padding: 12px; border-radius: 4px; margin-bottom: 15px;">',
                    '<strong><i class="fa fa-exclamation-circle"></i> ' + gettext('Datacenter firewall is disabled!') + '</strong><br>',
                    gettext('No firewall rules take effect until it is enabled at Datacenter → Firewall → Options.') + ' ',
                    gettext('PVE always allows management access (8006, 22) from the local network, so you are not locked out as long as you connect from there.'),
                    '</div>'
                );
            }

            // ---- Applied presets ----
            html.push('<h3 style="margin: 10px 0;">' + gettext('Applied presets') + '</h3>');
            var applied = [];
            [['cluster', gettext('all nodes (cluster.fw)')], ['host', Ext.String.format(gettext('only {0} (host.fw)'), node)]].forEach(function(sc) {
                Ext.Object.each((data.applied || {})[sc[0]] || {}, function(id, count) {
                    applied.push({ id: id, scope: sc[0], scopeText: sc[1], count: count });
                });
            });
            if (!applied.length) {
                html.push('<div style="color: #999; padding: 5px 0 15px;">' + gettext('No presets applied.') + '</div>');
            } else {
                html.push('<table style="border-collapse: collapse; margin-bottom: 15px;">');
                applied.forEach(function(a) {
                    var p = me.presetById(a.id);
                    html.push(
                        '<tr style="border-bottom: 1px solid rgba(128,128,128,0.3);">',
                        '<td style="padding: 6px 12px 6px 0;"><b>' + Ext.htmlEncode(p.name) + '</b></td>',
                        '<td style="padding: 6px 12px; color: #888;">' + Ext.htmlEncode(a.scopeText) + '</td>',
                        '<td style="padding: 6px 12px; color: #888;">' + a.count + ' ' + gettext('entries') + '</td>',
                        '<td style="padding: 6px 0;"><a href="#" class="pve-homelab-preset-remove" data-preset="' + Ext.htmlEncode(a.id) +
                            '" data-scope="' + a.scope + '"><i class="fa fa-trash-o"></i> ' + gettext('Remove') + '</a></td>',
                        '</tr>'
                    );
                });
                html.push('</table>');
            }

            // ---- Preset cards ----
            html.push(
                '<h3 style="margin: 10px 0;">' + gettext('Quick Presets') + '</h3>',
                '<p style="color: #888; margin-bottom: 10px;">' +
                gettext('Click a preset to add its rules. You choose whether they apply to all nodes or only to this node, and optionally from which source.') +
                '</p>',
                '<div style="display: flex; gap: 10px; flex-wrap: wrap; margin-bottom: 25px;">'
            );
            (data.presets || []).forEach(function(p) {
                var st = view.presetStyle[p.id] || ['fa-shield', '#7f8c8d'];
                var desc = p.id === 'lockdown'
                    ? gettext('PVE GUI, SSH, SPICE, VNC, migration only from one network')
                    : p.ports;
                html.push(
                    '<div class="pve-homelab-preset-card" data-preset="' + Ext.htmlEncode(p.id) + '" ',
                    'style="flex: 0 0 calc(25% - 10px); min-width: 180px; background: rgba(128,128,128,0.06); border: 2px solid rgba(128,128,128,0.3); ',
                    'border-radius: 8px; padding: 15px; cursor: pointer;" ',
                    'onmouseover="this.style.borderColor=\'' + st[1] + '\'" onmouseout="this.style.borderColor=\'rgba(128,128,128,0.3)\'">',
                    '<div style="font-size: 1.5em; color: ' + st[1] + '; margin-bottom: 5px;"><i class="fa ' + st[0] + '"></i></div>',
                    '<div style="font-weight: bold;">' + Ext.htmlEncode(p.name) + '</div>',
                    '<div style="font-size: 0.8em; color: #888; margin-top: 3px;">' + Ext.htmlEncode(desc) + '</div>',
                    '</div>'
                );
            });
            html.push('</div>');

            // ---- Guest Firewall Overview ----
            html.push('<h3 style="margin: 15px 0 10px;">' + gettext('Guest Firewall Status') + '</h3>');
            var guests = data.guests || [];
            if (guests.length === 0) {
                html.push('<div style="color: #999; padding: 10px;">' + gettext('No guests found on this node.') + '</div>');
            } else {
                html.push(
                    '<table style="width: 100%; border-collapse: collapse;"><thead><tr style="background: rgba(128,128,128,0.16);">',
                    '<th style="padding: 8px; text-align: left;">VMID</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Name') + '</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Type') + '</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Firewall') + '</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Rules') + '</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Policy In') + '</th>',
                    '</tr></thead><tbody>'
                );
                guests.forEach(function(g) {
                    var fwIcon = g.firewall_enabled
                        ? '<span style="color: #27ae60;"><i class="fa fa-shield"></i> ' + gettext('On') + '</span>'
                        : '<span style="color: #999;"><i class="fa fa-shield"></i> ' + gettext('Off') + '</span>';
                    var policyColor = g.policy_in === 'DROP' ? '#e74c3c' : (g.policy_in === 'REJECT' ? '#e67e22' : '#27ae60');
                    html.push(
                        '<tr style="border-bottom: 1px solid rgba(128,128,128,0.3);">',
                        '<td style="padding: 8px;">' + (g.vmid || '-') + '</td>',
                        '<td style="padding: 8px;">' + Ext.htmlEncode(g.name || '') + '</td>',
                        '<td style="padding: 8px;">' + (g.type === 'qemu' ? 'VM' : 'CT') + '</td>',
                        '<td style="padding: 8px;">' + fwIcon + '</td>',
                        '<td style="padding: 8px;">' + (g.rule_count || 0) + '</td>',
                        '<td style="padding: 8px;"><span style="color: ' + policyColor + ';">' + Ext.htmlEncode(g.policy_in || 'ACCEPT') + '</span></td>',
                        '</tr>'
                    );
                });
                html.push('</tbody></table>');
            }

            view.down('#overviewContent')?.setHtml(html.join(''));

            Ext.defer(function() {
                var el = view.down('#overviewContent')?.getEl();
                if (!el) { return; }
                el.dom.querySelectorAll('.pve-homelab-preset-card').forEach(function(card) {
                    card.addEventListener('click', function() { me.applyPreset(this.getAttribute('data-preset')); });
                });
                el.dom.querySelectorAll('.pve-homelab-preset-remove').forEach(function(a) {
                    a.addEventListener('click', function(ev) {
                        ev.preventDefault();
                        me.removePreset(this.getAttribute('data-preset'), this.getAttribute('data-scope'));
                    });
                });
            }, 50);
        },

        applyPreset: function(presetId) {
            var me = this;
            var p = me.presetById(presetId);
            var node = PVE.homelab.getNode(me.getView());
            var isLockdown = presetId === 'lockdown';

            var items = [
                {
                    xtype: 'component',
                    html: '<div style="color: #888; margin-bottom: 10px;">' + (isLockdown
                        ? gettext('Lockdown sets the firewall alias "local_network" to the network below. PVE then allows the web GUI (8006), SSH, SPICE, VNC and migration only from there, and the input policy is set to DROP.') +
                          '<br><br><b style="color: #c0392b;">' + gettext('Make sure the computer you are using is inside this network, otherwise you lock yourself out once the datacenter firewall is enabled.') + '</b>'
                        : Ext.htmlEncode(p.ports)) + '</div>',
                },
            ];
            if (!p.cluster_only) {
                items.push({
                    xtype: 'proxmoxKVComboBox', name: 'scope', fieldLabel: gettext('Apply to'), value: 'cluster',
                    comboItems: [['cluster', gettext('all nodes (Datacenter, cluster.fw)')], ['host', Ext.String.format(gettext('only this node: {0} (host.fw)'), node)]],
                });
            }
            items.push({
                xtype: 'textfield', name: 'source', fieldLabel: gettext('Only from (source)'),
                allowBlank: !p.need_source,
                emptyText: p.need_source ? '192.168.1.0/24' : gettext('anywhere (e.g. 192.168.1.0/24 or +ipset)'),
            });

            PVE.homelab.formWindow(Ext.String.format(gettext('Apply preset "{0}"'), p.name), 540, items, gettext('Apply'), function(values, win) {
                var doApply = function() {
                    values.preset = presetId;
                    PVE.homelab.request({
                        url: me.api('firewall-preset'),
                        params: values,
                        win: win,
                        success: function(data) {
                            me.setStatus(PVE.homelab.resultHtml(true, data.message));
                            me.loadOverview();
                        },
                    });
                };
                if (isLockdown) {
                    me.previewLockdown(values, win);
                } else {
                    doApply();
                }
            });
        },

        // Lockdown: preview of the cluster.fw lines + client IP check, then typed confirmation,
        // apply with automatic rollback and the "Keep these changes?" countdown
        previewLockdown: function(values, win) {
            var me = this;
            win.mask(gettext('Please wait...'));
            Proxmox.Utils.API2Request({
                url: me.api('firewall-preset'),
                method: 'POST',
                params: { preset: 'lockdown', source: values.source, preview: 1 },
                failure: function(r) {
                    win.unmask();
                    Ext.Msg.alert(gettext('Error'), r.htmlStatus);
                },
                success: function(r) {
                    var d = r.result.data || {};
                    var outside = !d.client_in_source;
                    win.close();
                    var ipText = d.client_ip
                        ? Ext.String.format(gettext('Your IP address as seen by the host: {0}'), d.client_ip) + ' - ' +
                            (outside ? Ext.String.format(gettext('NOT inside {0}!'), values.source) : Ext.String.format(gettext('inside {0}.'), values.source))
                        : gettext('Your IP address is not known (local request).');
                    PVE.homelab.previewWindow({
                        title: gettext('Lockdown: preview'),
                        intro: Ext.String.format(gettext('These lines will be written to {0}:'), d.file || 'cluster.fw'),
                        lines: (d.changes || []).concat(['', ipText]),
                        warning: outside
                            ? gettext('You would lock yourself out: the computer you are using is not in this network. Only continue if you will access the host from that network.')
                            : gettext('After applying you have 60 seconds to confirm that the GUI still works; otherwise the previous firewall configuration is restored automatically.'),
                        warnLevel: outside ? 'error' : 'info',
                        forceLabel: outside ? gettext('Apply anyway (I will access the host from that network)') : undefined,
                        confirmWord: 'LOCKDOWN',
                        applyText: gettext('Apply lockdown'),
                        onApply: function(pwin, force) {
                            var params = { preset: 'lockdown', source: values.source, rollback: 60 };
                            if (force) {
                                params.force = 1;
                            }
                            PVE.homelab.request({
                                url: me.api('firewall-preset'),
                                params: params,
                                win: pwin,
                                success: function(data) {
                                    me.setStatus(PVE.homelab.resultHtml(true, data.message));
                                    me.loadOverview();
                                    PVE.homelab.safeConfirm(data.rollback, {
                                        title: gettext('Keep the lockdown?'),
                                        text: data.message,
                                        onDone: function(result) {
                                            if (result !== 'kept') {
                                                me.setStatus(PVE.homelab.resultHtml(false, gettext('Lockdown reverted.')));
                                            }
                                            me.loadOverview();
                                        },
                                    });
                                },
                            });
                        },
                    });
                },
            });
        },

        removePreset: function(presetId, scope) {
            var me = this;
            var p = me.presetById(presetId);
            Ext.Msg.confirm(gettext('Remove preset'),
                Ext.String.format(gettext('Remove all rules of preset "{0}" ({1})?'), Ext.htmlEncode(p.name),
                    scope === 'host' ? 'host.fw' : 'cluster.fw'),
                function(btn) {
                    if (btn !== 'yes') { return; }
                    PVE.homelab.request({
                        url: me.api('firewall-preset'),
                        method: 'DELETE',
                        params: { preset: presetId, scope: scope },
                        success: function(data) {
                            me.setStatus(PVE.homelab.resultHtml(true, data.message));
                            me.loadOverview();
                        },
                    });
                });
        },

        onRefresh: function() {
            this.setStatus('');
            this.loadOverview();
        },
    },

    tbar: [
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

    items: [
        {
            xtype: 'component',
            itemId: 'overviewContent',
            html: '',
            style: 'padding: 15px;',
        },
    ],
});

/*
 * Registration: Add "Simple Firewall" tab to node view
 */
Ext.define('PVE.homelab.SimpleFirewallTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabSimpleFirewall',
            title: gettext('Simple Firewall'),
            iconCls: 'fa fa-shield',
            itemId: 'homelab-firewall',
        });
    },
});
