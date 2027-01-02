/*
 * PVE HomeLab Tools - Single Node Mode
 *
 * For single-node setups and small clusters (2 nodes without QDevice):
 * - Shows single-node relevant info (services to disable, quorum status)
 * - Provides quick actions: disable/enable HA services
 *
 * Integrates into: Node → "Single Node" tab
 * API endpoints used:
 *   GET  /api2/json/nodes/{node}/homelab-tools/single-node-status
 *   POST /api2/json/nodes/{node}/homelab-tools/single-node-apply
 */

// NOTE: an earlier version tried to suppress quorum/HA warnings by patching
// PVE.dc.Health.prototype.updateHealth. That method does not exist on
// PVE.dc.Health (it lives on the health widgets) and the check ran an API call
// before login, so it was removed. The panel below only reports status.

// ================================================================
// Single Node Status & Config Panel
// ================================================================
Ext.define('PVE.homelab.SingleNodePanel', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabSingleNode',

    title: gettext('Single Node Mode'),
    scrollable: true,
    bodyPadding: 15,

    layout: {
        type: 'vbox',
        align: 'stretch',
    },

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            this.loadStatus();
        },

        loadStatus: function() {
            var me = this;
            var view = me.getView();
            var node = view.pveSelNode?.data?.node || view.nodename || 'localhost';

            Proxmox.Utils.API2Request({
                url: '/nodes/' + encodeURIComponent(node) +
                     '/homelab-tools/single-node-status',
                method: 'GET',
                success: function(response) {
                    var data = response.result.data;
                    me.renderStatus(data);
                },
                failure: function(response) {
                    view.down('#statusContent')?.setHtml(
                        '<div style="color: #e74c3c; padding: 10px;">' +
                        '<i class="fa fa-exclamation-triangle"></i> ' +
                        gettext('Failed to load status: ') +
                        Ext.htmlEncode(PVE.homelab.errText(response)) +
                        '</div>'
                    );
                },
            });
        },

        renderStatus: function(data) {
            var view = this.getView();
            var html = [];

            // ---- Header ----
            var modeIcon, modeText, modeColor;
            if (data.node_count <= 1) {
                modeIcon = 'fa-server';
                modeText = gettext('Single Node (no cluster)');
                modeColor = '#3498db';
            } else if (data.node_count === 2) {
                modeIcon = 'fa-sitemap';
                modeText = Ext.String.format(gettext('{0}-Node Cluster'), data.node_count);
                modeColor = data.quorate ? '#27ae60' : '#e67e22';
            } else {
                modeIcon = 'fa-sitemap';
                modeText = Ext.String.format(gettext('{0}-Node Cluster'), data.node_count);
                modeColor = '#27ae60';
            }

            html.push(
                '<div style="background: rgba(128,128,128,0.10); border-radius: 8px; padding: 20px; margin-bottom: 20px;">',
                '<div style="display: flex; align-items: center; gap: 15px;">',
                '<i class="fa ' + modeIcon + ' fa-3x" style="color: ' + modeColor + ';"></i>',
                '<div>',
                '<h2 style="margin: 0; color: ' + modeColor + ';">' + modeText + '</h2>',
                '<span style="color: #888;">' + Ext.htmlEncode(data.hostname) + '</span>',
                '</div>',
                '</div>',
                '</div>'
            );

            // ---- Service Status Table ----
            html.push(
                '<h3 style="margin: 15px 0 10px;">' + gettext('Cluster Services') + '</h3>',
                '<table style="width: 100%; border-collapse: collapse; margin-bottom: 20px;">',
                '<thead>',
                '<tr style="background: rgba(128,128,128,0.16);">',
                '<th style="padding: 8px; text-align: left;">' + gettext('Service') + '</th>',
                '<th style="padding: 8px; text-align: left;">' + gettext('Status') + '</th>',
                '<th style="padding: 8px; text-align: left;">' + gettext('Recommendation') + '</th>',
                '</tr>',
                '</thead>',
                '<tbody>'
            );

            var services = data.services || [];
            services.forEach(function(svc) {
                var statusIcon, statusColor;
                if (svc.active) {
                    statusIcon = 'fa-check-circle';
                    statusColor = '#27ae60';
                } else {
                    statusIcon = 'fa-times-circle';
                    statusColor = '#999';
                }

                var recColor = '#666';
                var recIcon = 'fa-info-circle';
                if (svc.recommendation === 'disable') {
                    recColor = '#e67e22';
                    recIcon = 'fa-exclamation-triangle';
                } else if (svc.recommendation === 'keep') {
                    recColor = '#27ae60';
                    recIcon = 'fa-check';
                }

                html.push(
                    '<tr style="border-bottom: 1px solid rgba(128,128,128,0.3);">',
                    '<td style="padding: 8px;"><code>' + Ext.htmlEncode(svc.name) + '</code></td>',
                    '<td style="padding: 8px;">',
                    '<i class="fa ' + statusIcon + '" style="color: ' + statusColor + ';"></i> ',
                    svc.active ? gettext('Active') : gettext('Inactive'),
                    '</td>',
                    '<td style="padding: 8px;">',
                    '<i class="fa ' + recIcon + '" style="color: ' + recColor + ';"></i> ',
                    Ext.htmlEncode(svc.recommendation_text || ''),
                    '</td>',
                    '</tr>'
                );
            });

            html.push('</tbody></table>');

            // ---- Quick Info ----
            if (data.node_count <= 1) {
                html.push(
                    '<div style="background: rgba(52,152,219,0.14); border-left: 4px solid #3498db; padding: 12px; border-radius: 4px; margin-bottom: 15px;">',
                    '<strong><i class="fa fa-info-circle"></i> ' + gettext('Single Node Tips') + '</strong>',
                    '<ul style="margin: 8px 0 0 0; padding-left: 20px; color: #888;">',
                    '<li>' + gettext('HA services (pve-ha-crm, pve-ha-lrm) are not needed and can be safely disabled') + '</li>',
                    '<li>' + gettext('Corosync is not running without a cluster — no action needed') + '</li>',
                    '<li>' + gettext('No quorum issues possible on a single node without cluster configuration') + '</li>',
                    '</ul>',
                    '</div>'
                );
            } else if (data.node_count === 2) {
                html.push(
                    '<div style="background: rgba(230,126,34,0.14); border-left: 4px solid #e67e22; padding: 12px; border-radius: 4px; margin-bottom: 15px;">',
                    '<strong><i class="fa fa-exclamation-triangle"></i> ' + gettext('2-Node Cluster Tips') + '</strong>',
                    '<ul style="margin: 8px 0 0 0; padding-left: 20px; color: #888;">',
                    '<li>' + gettext('Consider adding a QDevice (e.g., Raspberry Pi) for reliable quorum') + '</li>',
                    '<li>' + gettext('Without QDevice: losing one node means losing quorum') + '</li>',
                    '<li>' + gettext('Alternative: Give primary node 2 votes in corosync.conf') + '</li>',
                    '</ul>',
                    '</div>'
                );
            }

            // ---- Quorum Info (if in cluster) ----
            if (data.node_count > 1) {
                html.push(
                    '<h3 style="margin: 15px 0 10px;">' + gettext('Quorum Status') + '</h3>',
                    '<table style="width: 100%; border-collapse: collapse;">',
                    '<tr style="border-bottom: 1px solid rgba(128,128,128,0.3);">',
                    '<td style="padding: 8px; font-weight: bold;">' + gettext('Quorate') + '</td>',
                    '<td style="padding: 8px;">',
                    data.quorate
                        ? '<span style="color: #27ae60;"><i class="fa fa-check-circle"></i> ' + gettext('Yes') + '</span>'
                        : '<span style="color: #e74c3c;"><i class="fa fa-times-circle"></i> ' + gettext('No') + '</span>',
                    '</td>',
                    '</tr>',
                    '<tr style="border-bottom: 1px solid rgba(128,128,128,0.3);">',
                    '<td style="padding: 8px; font-weight: bold;">' + gettext('Expected Votes') + '</td>',
                    '<td style="padding: 8px;">' + (data.expected_votes || '-') + '</td>',
                    '</tr>',
                    '<tr style="border-bottom: 1px solid rgba(128,128,128,0.3);">',
                    '<td style="padding: 8px; font-weight: bold;">' + gettext('Total Votes') + '</td>',
                    '<td style="padding: 8px;">' + (data.total_votes || '-') + '</td>',
                    '</tr>',
                    '</table>'
                );
            }

            view.down('#statusContent')?.setHtml(html.join(''));
        },

        onDisableHA: function() {
            var me = this;
            var view = me.getView();
            var node = view.pveSelNode?.data?.node || view.nodename || 'localhost';

            Ext.Msg.confirm(
                gettext('Disable HA Services'),
                gettext('This will disable pve-ha-crm and pve-ha-lrm services. ') +
                gettext('They are not needed on a single node. Continue?'),
                function(btn) {
                    if (btn !== 'yes') return;

                    Proxmox.Utils.API2Request({
                        url: '/nodes/' + encodeURIComponent(node) +
                             '/homelab-tools/single-node-apply',
                        method: 'POST',
                        params: { action: 'disable-ha' },
                        success: function(response) {
                            var data = response.result.data;
                            Ext.Msg.alert(
                                data.success ? gettext('Success') : gettext('Warning'),
                                Ext.htmlEncode(data.message)
                            );
                            me.loadStatus();
                        },
                        failure: function(response) {
                            Ext.Msg.alert(gettext('Error'), Ext.htmlEncode(PVE.homelab.errText(response)));
                        },
                    });
                }
            );
        },

        onEnableHA: function() {
            var me = this;
            var view = me.getView();
            var node = view.pveSelNode?.data?.node || view.nodename || 'localhost';

            Proxmox.Utils.API2Request({
                url: '/nodes/' + encodeURIComponent(node) +
                     '/homelab-tools/single-node-apply',
                method: 'POST',
                params: { action: 'enable-ha' },
                success: function(response) {
                    var data = response.result.data;
                    Ext.Msg.alert(
                        data.success ? gettext('Success') : gettext('Warning'),
                        Ext.htmlEncode(data.message)
                    );
                    me.loadStatus();
                },
                failure: function(response) {
                    Ext.Msg.alert(gettext('Error'), Ext.htmlEncode(PVE.homelab.errText(response)));
                },
            });
        },

        onRefresh: function() {
            this.loadStatus();
        },
    },

    tbar: [
        {
            text: gettext('Disable HA Services'),
            iconCls: 'fa fa-power-off',
            handler: 'onDisableHA',
            tooltip: gettext('Disable pve-ha-crm and pve-ha-lrm (not needed on single node)'),
        },
        {
            text: gettext('Enable HA Services'),
            iconCls: 'fa fa-play',
            handler: 'onEnableHA',
            tooltip: gettext('Re-enable HA services (needed when joining a cluster)'),
        },
        '-',
        {
            text: gettext('Refresh'),
            iconCls: 'fa fa-refresh',
            handler: 'onRefresh',
        },
    ],

    items: [
        {
            xtype: 'component',
            itemId: 'statusContent',
            html: '<div style="padding: 20px; text-align: center; color: #999;">' +
                '<i class="fa fa-spinner fa-spin fa-2x"></i><br><br>' +
                gettext('Loading...') +
                '</div>',
        },
    ],
});

/*
 * Registration: Add "Single Node" tab to node view
 */
Ext.define('PVE.homelab.SingleNodeTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabSingleNode',
            title: gettext('Single Node'),
            iconCls: 'fa fa-home',
            itemId: 'homelab-singlenode',
        });
    },
});

