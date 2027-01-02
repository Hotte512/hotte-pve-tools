/*
 * Hotte Lab Tools for Proxmox VE - Certificates
 *
 * Expiry overview of the PVE certificates of all cluster nodes and of the
 * certificates managed by NPMplus (Reverse Proxy tab).
 *
 * Integrates into: Node -> "Certificates" tab
 * API endpoint: GET /nodes/{node}/homelab-tools/certificates
 */

Ext.define('PVE.homelab.CertificatesPanel', {
    extend: 'Ext.grid.Panel',
    alias: 'widget.pveHomelabCertificates',

    title: gettext('Certificate expiry'),

    viewConfig: { stripeRows: true, deferEmptyText: false },
    emptyText: gettext('No certificates found.'),

    store: {
        fields: ['source', 'name', 'domains', 'issuer', 'subject', 'notafter', 'days_left', 'file', 'error'],
        sorters: [{ property: 'days_left', direction: 'ASC' }],
        data: [],
    },

    columns: [
        { text: gettext('Source'), dataIndex: 'source', width: 90, renderer: Ext.htmlEncode },
        { text: gettext('Name'), dataIndex: 'name', flex: 1, renderer: Ext.htmlEncode },
        { text: gettext('Domains / SAN'), dataIndex: 'domains', flex: 2, renderer: Ext.htmlEncode },
        { text: gettext('Issuer'), dataIndex: 'issuer', flex: 1, renderer: Ext.htmlEncode },
        {
            text: gettext('Expires'), dataIndex: 'notafter', width: 140,
            renderer: function(v, m, r) {
                if (r.data.error) { return '<span style="color: #e74c3c;">' + Ext.htmlEncode(r.data.error) + '</span>'; }
                return PVE.homelab.formatTime(v);
            },
        },
        {
            text: gettext('Days left'), dataIndex: 'days_left', width: 100,
            renderer: function(v, meta) {
                if (v === undefined || v === null) { return '-'; }
                var color = v < 0 ? '#e74c3c' : (v < 14 ? '#e74c3c' : (v < 30 ? '#e67e22' : '#27ae60'));
                if (v < 14) { meta.tdStyle = 'background: rgba(231,76,60,0.14);'; }
                return '<span style="color: ' + color + '; font-weight: bold;">' + (v < 0 ? gettext('expired') : v) + '</span>';
            },
        },
    ],

    tbar: [
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
    ],

    dockedItems: [
        { xtype: 'component', dock: 'top', itemId: 'noteContent', padding: '0 15', html: '' },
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
                url: PVE.homelab.api(view, 'certificates'),
                method: 'GET',
                timeout: 120000,
                success: function(response) {
                    var d = response.result.data;
                    view.getStore().loadData(d.certificates || []);
                    view.down('#noteContent').setHtml(d.note ? PVE.homelab.hint(d.note, 'info') : '');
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

Ext.define('PVE.homelab.CertificatesTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabCertificates',
            title: gettext('Certificates'),
            iconCls: 'fa fa-certificate',
            itemId: 'homelab-certs',
        });
    },
});
