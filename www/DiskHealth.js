/*
 * Hotte Lab Tools for Proxmox VE - Disk Health
 *
 * One-page SMART summary of all disks (health, temperature, power-on hours,
 * wearout, reallocated/pending sectors, NVMe media errors) and ZFS pool state.
 * Disks in standby are not woken up.
 *
 * Integrates into: Node -> "Disk Health" tab
 * API endpoint: GET /nodes/{node}/homelab-tools/disk-health
 */

Ext.define('PVE.homelab.DiskHealthPanel', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabDiskHealth',

    title: gettext('Disk Health'),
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
            view.down('#statusBar').setHtml('<i class="fa fa-spinner fa-spin"></i> ' + gettext('Reading SMART data...'));
            Proxmox.Utils.API2Request({
                url: PVE.homelab.api(view, 'disk-health'),
                method: 'GET',
                timeout: 180000,
                success: function(response) {
                    var d = response.result.data;
                    view.down('#diskGrid').getStore().loadData(d.disks || []);
                    view.down('#poolGrid').getStore().loadData(d.pools || []);
                    view.down('#poolGrid').setHidden(!(d.pools || []).length);
                    var bad = (d.disks || []).filter(function(x) { return (x.warnings || []).length; }).length +
                        (d.pools || []).filter(function(p) { return p.health !== 'ONLINE'; }).length;
                    var html = '';
                    if (!d.smartctl) {
                        html = PVE.homelab.hint(gettext('smartctl not found: apt install smartmontools'), 'error');
                    } else if (bad) {
                        html = PVE.homelab.hint(Ext.String.format(gettext('{0} disk(s)/pool(s) need attention.'), bad), 'warn');
                    } else {
                        html = PVE.homelab.hint(gettext('All disks and pools look healthy.'), 'info');
                    }
                    view.down('#statusContent').setHtml(html);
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

    tbar: [
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
    ],

    items: [
        { xtype: 'component', itemId: 'statusContent', padding: '0 15 10 15', html: '' },
        {
            xtype: 'grid',
            itemId: 'diskGrid',
            title: gettext('Disks'),
            flex: 2,
            minHeight: 180,
            viewConfig: { stripeRows: true, deferEmptyText: false },
            emptyText: gettext('No disks found.'),
            store: {
                fields: ['dev', 'model', 'serial', 'size', 'type', 'health', 'temperature', 'power_on_hours', 'wearout', 'warnings'],
                sorters: ['dev'],
                data: [],
            },
            columns: [
                { text: gettext('Device'), dataIndex: 'dev', width: 110, renderer: Ext.htmlEncode },
                { text: gettext('Type'), dataIndex: 'type', width: 65, renderer: function(v) { return Ext.htmlEncode(String(v).toUpperCase()); } },
                { text: gettext('Model'), dataIndex: 'model', flex: 1, renderer: Ext.htmlEncode },
                { text: gettext('Serial'), dataIndex: 'serial', width: 150, renderer: Ext.htmlEncode },
                { text: gettext('Size'), dataIndex: 'size', width: 90, renderer: function(v) { return v ? Proxmox.Utils.format_size(v) : '-'; } },
                {
                    text: 'SMART', dataIndex: 'health', width: 100,
                    renderer: function(v) {
                        var c = { PASSED: '#27ae60', FAILED: '#e74c3c', STANDBY: '#3498db' }[v] || '#999';
                        var t = v === 'STANDBY' ? gettext('standby') : v;
                        return '<span style="color: ' + c + '; font-weight: bold;">' + Ext.htmlEncode(t) + '</span>';
                    },
                },
                {
                    text: gettext('Temp.'), dataIndex: 'temperature', width: 70,
                    renderer: function(v, m, r) {
                        if (v === undefined || v === null) { return '-'; }
                        var hot = r.data.type === 'hdd' ? v >= 55 : v >= 70;
                        return '<span style="color: ' + (hot ? '#e74c3c' : 'inherit') + ';">' + v + ' °C</span>';
                    },
                },
                {
                    text: gettext('Power on'), dataIndex: 'power_on_hours', width: 100,
                    renderer: function(v) {
                        if (v === undefined || v === null) { return '-'; }
                        return v + ' h' + (v > 24 * 365 ? ' (' + (v / 24 / 365).toFixed(1) + ' ' + gettext('y') + ')' : '');
                    },
                },
                {
                    text: gettext('Wearout'), dataIndex: 'wearout', width: 80,
                    renderer: function(v) {
                        if (v === undefined || v === null) { return '-'; }
                        return '<span style="color: ' + (v >= 80 ? '#e74c3c' : (v >= 50 ? '#e67e22' : 'inherit')) + ';">' + v + ' %</span>';
                    },
                },
                {
                    text: gettext('Warnings'), dataIndex: 'warnings', flex: 1,
                    renderer: function(v, meta) {
                        if (!v || !v.length) { return '<span style="color: #27ae60;"><i class="fa fa-check"></i></span>'; }
                        meta.tdStyle = 'background: rgba(230,126,34,0.14);';
                        return '<span style="color: #e67e22;"><i class="fa fa-exclamation-triangle"></i> ' + Ext.htmlEncode(v.join(', ')) + '</span>';
                    },
                },
            ],
        },
        {
            xtype: 'grid',
            itemId: 'poolGrid',
            title: gettext('ZFS pools'),
            flex: 1,
            minHeight: 150,
            hidden: true,
            viewConfig: { stripeRows: true },
            store: { fields: ['name', 'health', 'size', 'alloc', 'free', 'frag', 'cap', 'scan', 'errors'], data: [] },
            columns: [
                { text: gettext('Pool'), dataIndex: 'name', width: 120, renderer: Ext.htmlEncode },
                {
                    text: gettext('Health'), dataIndex: 'health', width: 100,
                    renderer: function(v) {
                        return '<span style="color: ' + (v === 'ONLINE' ? '#27ae60' : '#e74c3c') + '; font-weight: bold;">' + Ext.htmlEncode(v) + '</span>';
                    },
                },
                { text: gettext('Size'), dataIndex: 'size', width: 90, renderer: function(v) { return Proxmox.Utils.format_size(v); } },
                { text: gettext('Used'), dataIndex: 'cap', width: 70, renderer: function(v) { return Ext.htmlEncode(v) + ' %'; } },
                { text: gettext('Frag.'), dataIndex: 'frag', width: 70, renderer: function(v) { return Ext.htmlEncode(v) + ' %'; } },
                { text: gettext('Last scrub / resilver'), dataIndex: 'scan', flex: 2, renderer: Ext.htmlEncode },
                { text: gettext('Errors'), dataIndex: 'errors', flex: 1, renderer: Ext.htmlEncode },
            ],
        },
    ],
});

Ext.define('PVE.homelab.DiskHealthTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabDiskHealth',
            title: gettext('Disk Health'),
            iconCls: 'fa fa-heartbeat',
            itemId: 'homelab-disks',
        });
    },
});
