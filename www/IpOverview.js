/*
 * Hotte Lab Tools for Proxmox VE - IP Overview
 *
 * All network interfaces of the guests of this node with configured and live
 * IP addresses (QEMU guest agent / CT network namespace), bridge, VLAN and MAC, plus the
 * host addresses. Addresses used more than once are highlighted.
 *
 * Integrates into: Node -> "IP Overview" tab
 * API endpoint: GET /nodes/{node}/homelab-tools/ip-overview
 */

Ext.define('PVE.homelab.IpOverviewPanel', {
    extend: 'Ext.grid.Panel',
    alias: 'widget.pveHomelabIpOverview',

    title: gettext('IP Overview'),

    viewConfig: { stripeRows: true, deferEmptyText: false },
    emptyText: gettext('No guests on this node.'),

    store: {
        fields: ['vmid', 'name', 'type', 'running', 'net', 'bridge', 'vlan', 'mac', 'config_ip', 'live_ips', 'duplicate', 'firewall', 'live_status', 'live_error', 'effective_ip', 'effective_source'],
        sorters: ['vmid', 'net'],
        data: [],
    },

    columns: [
        { text: 'ID', dataIndex: 'vmid', width: 70 },
        {
            text: gettext('Name'), dataIndex: 'name', flex: 1,
            renderer: function(v, m, r) {
                var icon = r.data.type === 'qemu' ? 'fa-desktop' : 'fa-cube';
                var color = r.data.running ? '#27ae60' : '#999';
                return '<i class="fa ' + icon + '" style="color: ' + color + ';"></i> ' + Ext.htmlEncode(v);
            },
        },
        { text: gettext('Interface'), dataIndex: 'net', width: 80 },
        { text: gettext('Bridge'), dataIndex: 'bridge', width: 90, renderer: Ext.htmlEncode },
        { text: 'VLAN', dataIndex: 'vlan', width: 60, renderer: Ext.htmlEncode },
        { text: 'MAC', dataIndex: 'mac', width: 150, renderer: Ext.htmlEncode },
        {
            text: gettext('Configured'), dataIndex: 'config_ip', flex: 1,
            renderer: function(v, m, r) {
                var eff = r.data.effective_ip;
                if (eff && r.data.effective_source === 'live') {
                    // config says dhcp/auto/empty: show the address actually in use
                    var label = v ? Ext.htmlEncode(v) + ' ' : '';
                    return label + '&rarr; <b>' + Ext.htmlEncode(eff) + '</b>';
                }
                return v ? Ext.htmlEncode(v) : '<span style="color: #999;">-</span>';
            },
        },
        {
            text: gettext('Live (agent / CT)'), dataIndex: 'live_ips', flex: 2,
            renderer: function(v, m, r) {
                if (v && v.length) {
                    return Ext.htmlEncode(v.join(', '));
                }
                var grey = function(t) { return '<span style="color: #999;">' + Ext.htmlEncode(t) + '</span>'; };
                var err = r.data.live_error ? ': ' + r.data.live_error : '';
                switch (r.data.live_status) {
                    case 'agent-off':
                        return grey(gettext('QEMU Guest Agent is disabled - enable it in the VM options'));
                    case 'agent-error':
                        return '<span style="color: #e74c3c;"><i class="fa fa-exclamation-circle"></i> ' +
                            Ext.htmlEncode(gettext('guest agent not reachable') + err) + '</span>';
                    case 'agent':
                        return grey(gettext('guest agent reported no address'));
                    case 'lxc':
                        return r.data.live_error
                            ? '<span style="color: #e74c3c;"><i class="fa fa-exclamation-circle"></i> ' +
                                Ext.htmlEncode(gettext('cannot read CT addresses') + err) + '</span>'
                            : grey('-');
                    case 'stopped':
                        return grey(gettext('stopped'));
                    default:
                        return grey('-');
                }
            },
        },
        {
            text: gettext('Duplicate'), dataIndex: 'duplicate', width: 140,
            renderer: function(v, meta) {
                if (!v) { return ''; }
                meta.tdStyle = 'background: rgba(231,76,60,0.14);';
                return '<span style="color: #e74c3c;"><i class="fa fa-exclamation-triangle"></i> ' + Ext.htmlEncode(v) + '</span>';
            },
        },
        { text: gettext('Firewall'), dataIndex: 'firewall', width: 80, renderer: Proxmox.Utils.format_boolean },
    ],

    tbar: [
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
    ],

    dockedItems: [
        { xtype: 'component', dock: 'top', itemId: 'hostContent', padding: '10 15', html: '' },
    ],

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            this.load();
        },

        load: function() {
            var me = this;
            var view = me.getView();
            view.down('#statusBar').setHtml('<i class="fa fa-spinner fa-spin"></i> ' + gettext('Loading...'));
            Proxmox.Utils.API2Request({
                url: PVE.homelab.api(view, 'ip-overview'),
                method: 'GET',
                timeout: 120000,
                success: function(response) {
                    var d = response.result.data;
                    view.getStore().loadData(d.guests || []);
                    var html = ['<div style="display: flex; gap: 12px; flex-wrap: wrap;">'];
                    (d.host || []).forEach(function(i) {
                        html.push(PVE.homelab.card(gettext('Host') + ' ' + i.name, (i.ips || []).join(', '), 'fa-server', '#3498db'));
                    });
                    html.push('</div>');
                    var dups = (d.guests || []).filter(function(g) { return g.duplicate; }).length;
                    if (dups) {
                        html.push(PVE.homelab.hint(gettext('Some addresses are used more than once (see column "Duplicate").'), 'warn'));
                    }
                    view.down('#hostContent').setHtml(html.join(''));
                    view.down('#statusBar').setHtml('');
                },
                failure: function(response) {
                    view.down('#statusBar').setHtml(PVE.homelab.resultHtml(false, PVE.homelab.errText(response)));
                },
            });
        },

        onRefresh: function() {
            this.load();
        },
    },
});

Ext.define('PVE.homelab.IpOverviewTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabIpOverview',
            title: gettext('IP Overview'),
            iconCls: 'fa fa-list-ol',
            itemId: 'homelab-ips',
        });
    },
});
