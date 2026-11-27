/*
 * PVE HomeLab Tools - Simple Firewall
 *
 * Simplified firewall management for HomeLab users:
 * - One-click presets (Web Server, Mail, SSH, etc.)
 * - Visual overview of active rules per VM/CT
 * - Quick enable/disable per guest
 * - Works WITH the existing PVE firewall, not against it
 *
 * Integrates into: Node → "Simple Firewall" tab
 * API endpoints used:
 *   GET  /api2/json/nodes/{node}/homelab-tools/firewall-overview
 *   POST /api2/json/nodes/{node}/homelab-tools/firewall-preset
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

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            this.loadOverview();
        },

        getNode: function() {
            var view = this.getView();
            return view.pveSelNode?.data?.node || view.nodename || 'localhost';
        },

        loadOverview: function() {
            var me = this;
            var view = me.getView();
            var node = me.getNode();

            view.down('#overviewContent')?.setHtml(
                '<div style="padding: 20px; text-align: center; color: #999;">' +
                '<i class="fa fa-spinner fa-spin fa-2x"></i></div>'
            );

            Proxmox.Utils.API2Request({
                url: '/nodes/' + encodeURIComponent(node) +
                     '/homelab-tools/firewall-overview',
                method: 'GET',
                success: function(response) {
                    me.renderOverview(response.result.data);
                },
                failure: function(response) {
                    view.down('#overviewContent')?.setHtml(
                        '<div style="color: #e74c3c; padding: 15px;">' +
                        '<i class="fa fa-exclamation-triangle"></i> ' +
                        Ext.htmlEncode(response.htmlStatus) + '</div>'
                    );
                },
            });
        },

        renderOverview: function(data) {
            var me = this;
            var view = me.getView();
            var html = [];

            // ---- Cluster/Host Firewall Status ----
            var dcEnabled = data.datacenter_enabled;
            var hostEnabled = data.host_enabled;
            var backend = data.backend || 'iptables';

            html.push(
                '<div style="display: flex; gap: 15px; margin-bottom: 20px; flex-wrap: wrap;">'
            );

            // DC status card
            html.push(me.renderStatusCard(
                'Datacenter Firewall',
                dcEnabled,
                dcEnabled ? gettext('Enabled') : gettext('Disabled — no rules will work!'),
                'fa-globe',
                dcEnabled ? '#27ae60' : '#e74c3c'
            ));

            // Host status card
            html.push(me.renderStatusCard(
                'Host Firewall',
                hostEnabled,
                hostEnabled ? gettext('Enabled') : gettext('Disabled'),
                'fa-server',
                hostEnabled ? '#27ae60' : '#e67e22'
            ));

            // Backend card
            html.push(
                '<div style="flex: 1; min-width: 180px; background: #f8f9fa; border-radius: 8px; padding: 15px;">',
                '<div style="color: #666; font-size: 0.85em;">' + gettext('Backend') + '</div>',
                '<div style="font-size: 1.2em; font-weight: bold; color: #3498db;">',
                '<i class="fa fa-shield"></i> ',
                Ext.htmlEncode(backend),
                '</div>',
                '</div>'
            );

            html.push('</div>');

            // ---- Warning if DC firewall is off ----
            if (!dcEnabled) {
                html.push(
                    '<div style="background: #ffeaea; border-left: 4px solid #e74c3c; padding: 12px; border-radius: 4px; margin-bottom: 20px;">',
                    '<strong><i class="fa fa-exclamation-circle"></i> ' +
                    gettext('Datacenter firewall is disabled!') + '</strong><br>',
                    gettext('No firewall rules will take effect until the datacenter firewall is enabled.') + ' ',
                    gettext('Enable it at Datacenter → Firewall → Options.') + '<br><br>',
                    '<strong>' + gettext('Warning:') + '</strong> ' +
                    gettext('Enabling without rules will lock you out! Add access rules first.'),
                    '</div>'
                );
            }

            // ---- Preset Buttons ----
            html.push(
                '<h3 style="margin: 15px 0 10px;">' + gettext('Quick Presets') + '</h3>',
                '<p style="color: #666; margin-bottom: 10px;">' +
                gettext('Apply a preset to the host firewall. This adds rules to /etc/pve/firewall/cluster.fw.') +
                '</p>'
            );

            // Presets rendered as the grid below
            html.push(
                '<div style="display: flex; gap: 10px; flex-wrap: wrap; margin-bottom: 25px;">'
            );

            var presets = [
                { id: 'webserver', name: 'Web Server', icon: 'fa-globe', desc: 'HTTP (80) + HTTPS (443)', color: '#3498db' },
                { id: 'ssh', name: 'SSH', icon: 'fa-terminal', desc: 'SSH (22)', color: '#2ecc71' },
                { id: 'mail', name: 'Mail Server', icon: 'fa-envelope', desc: 'SMTP (25/587) + IMAP (993) + POP3 (995)', color: '#e67e22' },
                { id: 'dns', name: 'DNS', icon: 'fa-sitemap', desc: 'DNS (53 TCP+UDP)', color: '#9b59b6' },
                { id: 'database', name: 'Database', icon: 'fa-database', desc: 'MySQL (3306) + PostgreSQL (5432)', color: '#e74c3c' },
                { id: 'monitoring', name: 'Monitoring', icon: 'fa-line-chart', desc: 'Grafana (3000) + Prometheus (9090)', color: '#1abc9c' },
                { id: 'pveaccess', name: 'PVE Access', icon: 'fa-lock', desc: 'PVE GUI (8006) + SSH (22) + SPICE (3128)', color: '#34495e' },
                { id: 'lockdown', name: 'Lockdown', icon: 'fa-shield', desc: 'Only PVE GUI (8006) from management net', color: '#c0392b' },
            ];

            presets.forEach(function(preset) {
                html.push(
                    '<div class="pve-homelab-preset-card" ',
                    'data-preset="' + preset.id + '" ',
                    'style="',
                    'flex: 0 0 calc(25% - 10px); min-width: 180px;',
                    'background: #fff; border: 2px solid #e0e0e0; border-radius: 8px;',
                    'padding: 15px; cursor: pointer; transition: all 0.2s;',
                    '" ',
                    'onmouseover="this.style.borderColor=\'' + preset.color + '\'; this.style.boxShadow=\'0 2px 8px rgba(0,0,0,0.1)\'" ',
                    'onmouseout="this.style.borderColor=\'#e0e0e0\'; this.style.boxShadow=\'none\'" ',
                    '>',
                    '<div style="font-size: 1.5em; color: ' + preset.color + '; margin-bottom: 5px;">',
                    '<i class="fa ' + preset.icon + '"></i>',
                    '</div>',
                    '<div style="font-weight: bold;">' + Ext.htmlEncode(preset.name) + '</div>',
                    '<div style="font-size: 0.8em; color: #888; margin-top: 3px;">',
                    Ext.htmlEncode(preset.desc),
                    '</div>',
                    '</div>'
                );
            });

            html.push('</div>');

            // ---- Guest Firewall Overview ----
            html.push(
                '<h3 style="margin: 15px 0 10px;">' + gettext('Guest Firewall Status') + '</h3>'
            );

            var guests = data.guests || [];
            if (guests.length === 0) {
                html.push(
                    '<div style="color: #999; padding: 10px;">' +
                    gettext('No guests found on this node.') + '</div>'
                );
            } else {
                html.push(
                    '<table style="width: 100%; border-collapse: collapse;">',
                    '<thead>',
                    '<tr style="background: #f0f0f0;">',
                    '<th style="padding: 8px; text-align: left;">' + gettext('VMID') + '</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Name') + '</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Type') + '</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Firewall') + '</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Rules') + '</th>',
                    '<th style="padding: 8px; text-align: left;">' + gettext('Policy In') + '</th>',
                    '</tr>',
                    '</thead>',
                    '<tbody>'
                );

                guests.forEach(function(g) {
                    var fwIcon = g.firewall_enabled
                        ? '<span style="color: #27ae60;"><i class="fa fa-shield"></i> ' + gettext('On') + '</span>'
                        : '<span style="color: #999;"><i class="fa fa-shield"></i> ' + gettext('Off') + '</span>';

                    var typeLabel = g.type === 'qemu' ? 'VM' : 'CT';
                    var policyColor = g.policy_in === 'DROP' ? '#e74c3c'
                        : (g.policy_in === 'REJECT' ? '#e67e22' : '#27ae60');

                    html.push(
                        '<tr style="border-bottom: 1px solid #eee;">',
                        '<td style="padding: 8px;">' + (g.vmid || '-') + '</td>',
                        '<td style="padding: 8px;">' + Ext.htmlEncode(g.name || '') + '</td>',
                        '<td style="padding: 8px;">' + typeLabel + '</td>',
                        '<td style="padding: 8px;">' + fwIcon + '</td>',
                        '<td style="padding: 8px;">' + (g.rule_count || 0) + '</td>',
                        '<td style="padding: 8px;">',
                        '<span style="color: ' + policyColor + ';">' + Ext.htmlEncode(g.policy_in || 'ACCEPT') + '</span>',
                        '</td>',
                        '</tr>'
                    );
                });

                html.push('</tbody></table>');
            }

            view.down('#overviewContent')?.setHtml(html.join(''));

            // Attach click handlers to preset cards
            Ext.defer(function() {
                var el = view.down('#overviewContent')?.getEl();
                if (!el) return;
                var cards = el.dom.querySelectorAll('.pve-homelab-preset-card');
                cards.forEach(function(card) {
                    card.addEventListener('click', function() {
                        var presetId = this.getAttribute('data-preset');
                        me.applyPreset(presetId);
                    });
                });
            }, 100);
        },

        renderStatusCard: function(label, enabled, statusText, icon, color) {
            return [
                '<div style="flex: 1; min-width: 180px; background: #f8f9fa; border-radius: 8px; padding: 15px;">',
                '<div style="color: #666; font-size: 0.85em;">' + gettext(label) + '</div>',
                '<div style="font-size: 1.2em; font-weight: bold; color: ' + color + ';">',
                '<i class="fa ' + icon + '"></i> ',
                Ext.htmlEncode(statusText),
                '</div>',
                '</div>',
            ].join('');
        },

        applyPreset: function(presetId) {
            var me = this;
            var node = me.getNode();

            // Find preset name for display
            var presetNames = {
                webserver: 'Web Server',
                ssh: 'SSH',
                mail: 'Mail Server',
                dns: 'DNS',
                database: 'Database',
                monitoring: 'Monitoring',
                pveaccess: 'PVE Access',
                lockdown: 'Lockdown',
            };

            var name = presetNames[presetId] || presetId;

            Ext.Msg.confirm(
                gettext('Apply Firewall Preset'),
                Ext.String.format(
                    gettext('Apply the "{0}" preset? This will add firewall rules to the cluster firewall config.'),
                    name
                ),
                function(btn) {
                    if (btn !== 'yes') return;

                    me.getView().down('#statusBar')?.setHtml(
                        '<i class="fa fa-spinner fa-spin"></i> ' +
                        gettext('Applying preset...')
                    );

                    Proxmox.Utils.API2Request({
                        url: '/nodes/' + encodeURIComponent(node) +
                             '/homelab-tools/firewall-preset',
                        method: 'POST',
                        params: { preset: presetId },
                        success: function(response) {
                            var data = response.result.data;
                            me.getView().down('#statusBar')?.setHtml(
                                '<span style="color: ' + (data.success ? '#27ae60' : '#e67e22') + ';">' +
                                '<i class="fa fa-' + (data.success ? 'check' : 'exclamation-triangle') + '"></i> ' +
                                Ext.htmlEncode(data.message) + '</span>'
                            );
                            me.loadOverview();
                        },
                        failure: function(response) {
                            me.getView().down('#statusBar')?.setHtml(
                                '<span style="color: #e74c3c;">' +
                                '<i class="fa fa-times"></i> ' +
                                Ext.htmlEncode(response.htmlStatus) + '</span>'
                            );
                        },
                    });
                }
            );
        },

        onRefresh: function() {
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
            style: 'padding-right: 10px; color: #666;',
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
