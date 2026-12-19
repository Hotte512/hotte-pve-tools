/*
 * PVE HomeLab Tools - Storage Reconnect Panel
 *
 * Adds a "Reconnect" button and status indicator to network storages
 * in the Proxmox VE GUI.
 *
 * Integrates into: Node → Storage panel (as additional toolbar action)
 * API endpoints used:
 *   GET  /api2/json/nodes/{node}/homelab-tools/storage-status
 *   POST /api2/json/nodes/{node}/homelab-tools/storage-reconnect
 */

Ext.define('PVE.homelab.StorageReconnectPanel', {
    extend: 'Ext.grid.Panel',
    alias: 'widget.pveHomelabStorageReconnect',

    title: gettext('Network Storage Status'),
    scrollable: true,

    viewConfig: {
        stripeRows: true,
        trackOver: true,
    },

    columns: [
        {
            text: gettext('Storage'),
            dataIndex: 'storage',
            flex: 1,
            renderer: function(value, meta, record) {
                var icon = record.data.type === 'nfs' ? 'fa-database' : 'fa-windows';
                return '<i class="fa ' + icon + '"></i> ' + Ext.htmlEncode(value);
            },
        },
        {
            text: gettext('Type'),
            dataIndex: 'type',
            width: 80,
            renderer: function(value) {
                return value ? value.toUpperCase() : '';
            },
        },
        {
            text: gettext('Server'),
            dataIndex: 'server',
            flex: 1,
            renderer: Ext.htmlEncode,
        },
        {
            text: gettext('Share'),
            dataIndex: 'share',
            flex: 1,
            renderer: Ext.htmlEncode,
        },
        {
            text: gettext('Status'),
            dataIndex: 'mounted',
            width: 120,
            renderer: function(value, meta, record) {
                if (record.data.stale) {
                    meta.tdCls = 'pve-homelab-status-stale';
                    return '<span style="color: #e67e22; font-weight: bold;">' +
                        '<i class="fa fa-exclamation-triangle"></i> ' +
                        gettext('Stale') + '</span>';
                }
                if (value) {
                    return '<span style="color: #27ae60;">' +
                        '<i class="fa fa-check-circle"></i> ' +
                        gettext('Connected') + '</span>';
                }
                return '<span style="color: #e74c3c;">' +
                    '<i class="fa fa-times-circle"></i> ' +
                    gettext('Disconnected') + '</span>';
            },
        },
        {
            text: gettext('Enabled'),
            dataIndex: 'enabled',
            width: 80,
            renderer: function(value) {
                return value
                    ? '<i class="fa fa-check" style="color: #27ae60;"></i>'
                    : '<i class="fa fa-minus" style="color: #999;"></i>';
            },
        },
        {
            text: gettext('Problem'),
            dataIndex: 'problem',
            flex: 2,
            renderer: function(value, meta) {
                if (!value) {
                    return '';
                }
                meta.tdAttr = 'data-qtip="' + Ext.htmlEncode(Ext.htmlEncode(value)) + '"';
                return '<span style="color: #e74c3c;">' + Ext.htmlEncode(value) + '</span>';
            },
        },
    ],

    store: {
        fields: [
            'storage', 'type', 'server', 'share',
            'mountpoint', 'mounted', 'stale', 'enabled', 'problem',
        ],
        proxy: {
            type: 'proxmox',
            url: '/api2/json/nodes/localhost/homelab-tools/storage-status',
        },
        sorters: [{ property: 'storage', direction: 'ASC' }],
    },

    tbar: [
        {
            text: gettext('Reconnect'),
            iconCls: 'fa fa-refresh',
            handler: 'onReconnect',
            disabled: true,
            itemId: 'reconnectBtn',
        },
        {
            text: gettext('Force Reconnect'),
            iconCls: 'fa fa-bolt',
            handler: 'onForceReconnect',
            disabled: true,
            itemId: 'forceReconnectBtn',
        },
        '-',
        {
            text: gettext('Refresh'),
            iconCls: 'fa fa-refresh',
            handler: 'onRefresh',
        },
        '->',
        {
            xtype: 'component',
            itemId: 'statusText',
            html: '',
            style: 'padding-right: 10px; color: #666;',
        },
    ],

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            var me = this;

            // Update node in store URL based on current node
            me.updateNodeUrl();

            view.getStore().load();
            me.refreshTask = PVE.homelab.startAutoRefresh(view, 30000);
        },

        updateNodeUrl: function() {
            var view = this.getView();
            var node = view.pveSelNode?.data?.node || view.nodename || 'localhost';
            var store = view.getStore();
            store.getProxy().setUrl(
                '/api2/json/nodes/' + encodeURIComponent(node) +
                '/homelab-tools/storage-status'
            );
        },

        onRefresh: function() {
            this.updateNodeUrl();
            this.getView().getStore().load();
        },

        onReconnect: function() {
            var me = this;
            Ext.Msg.confirm(
                gettext('Confirm'),
                gettext('The storage is unmounted and mounted again. VMs and containers with disks on it can hang or fail while it is away; running guests may keep using the old connection until they are restarted. Continue?'),
                function(btn) {
                    if (btn === 'yes') {
                        me.doReconnect(false);
                    }
                }
            );
        },

        onForceReconnect: function() {
            var me = this;
            Ext.Msg.confirm(
                gettext('Confirm'),
                gettext('Force reconnect also runs while a backup to this storage is in progress. The backup is not stopped; it will most likely fail. VMs and containers with disks on the storage can hang or fail. Continue?'),
                function(btn) {
                    if (btn === 'yes') {
                        me.doReconnect(true);
                    }
                }
            );
        },

        doReconnect: function(force) {
            var me = this;
            var view = me.getView();
            var selection = view.getSelection();

            if (!selection || selection.length === 0) {
                return;
            }

            var record = selection[0];
            var sid = record.data.storage;
            var node = view.pveSelNode?.data?.node || view.nodename || 'localhost';

            if (me.busy) {
                return;
            }
            var setBusy = function(busy) {
                me.busy = busy;
                view.down('#reconnectBtn').setDisabled(busy || !view.getSelection().length);
                view.down('#forceReconnectBtn').setDisabled(busy || !view.getSelection().length);
            };
            setBusy(true);

            var statusText = view.down('#statusText');
            statusText.setHtml(
                '<i class="fa fa-spinner fa-spin"></i> ' +
                Ext.String.format(gettext('Reconnecting {0}...'), Ext.htmlEncode(sid))
            );

            Proxmox.Utils.API2Request({
                url: '/nodes/' + encodeURIComponent(node) +
                     '/homelab-tools/storage-reconnect',
                method: 'POST',
                params: {
                    storage: sid,
                    force: force ? 1 : 0,
                },
                callback: function() {
                    setBusy(false);
                },
                success: function(response) {
                    var data = response.result.data;
                    if (data.success) {
                        statusText.setHtml(
                            '<span style="color: #27ae60;">' +
                            '<i class="fa fa-check"></i> ' +
                            Ext.htmlEncode(data.message) + '</span>'
                        );
                    } else {
                        statusText.setHtml(
                            '<span style="color: #e67e22;">' +
                            '<i class="fa fa-exclamation-triangle"></i> ' +
                            Ext.htmlEncode(data.message) + '</span>'
                        );
                    }
                    // Refresh grid
                    view.getStore().load();
                },
                failure: function(response, opts) {
                    statusText.setHtml(
                        '<span style="color: #e74c3c;">' +
                        '<i class="fa fa-times"></i> ' +
                        gettext('Error') + ': ' +
                        Ext.htmlEncode(response.htmlStatus) + '</span>'
                    );
                },
            });
        },
    },

    listeners: {
        selectionchange: function(sm, selections) {
            var view = this;
            var hasSelection = selections.length > 0 && !view.getController()?.busy;
            view.down('#reconnectBtn')?.setDisabled(!hasSelection);
            view.down('#forceReconnectBtn')?.setDisabled(!hasSelection);
        },
    },
});

/*
 * Registration: Add "Network Storage" tab to node view
 * This inserts our panel as a new tab when viewing a node.
 */
Ext.define('PVE.homelab.StorageReconnectTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        // Add our tab after the existing Storage tab
        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabStorageReconnect',
            title: gettext('Network Storage'),
            iconCls: 'fa fa-plug',
            requiredCaps: ['storage', 'Datastore.Audit'],
            itemId: 'homelab-storage',
        });
    },
});
