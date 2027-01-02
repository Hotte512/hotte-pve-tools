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
                var icons = {
                    nfs: 'fa-folder-open', cifs: 'fa-windows', pbs: 'fa-floppy-o', cephfs: 'fa-cubes', rbd: 'fa-cubes',
                    glusterfs: 'fa-sitemap', iscsi: 'fa-hdd-o', iscsidirect: 'fa-hdd-o', lvm: 'fa-th-large', zfs: 'fa-th',
                };
                var icon = icons[record.data.type] || 'fa-database';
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
                if (!record.data.reconnect) {
                    meta.tdAttr = 'data-qtip="' + Ext.htmlEncode(gettext('The connection is only checked for NFS and SMB/CIFS.')) + '"';
                    return '<span style="color: #999;">-</span>';
                }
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
            text: gettext('Guests'),
            dataIndex: 'guests',
            width: 190,
            renderer: function(value, meta, record) {
                var guests = value || [];
                var count = guests.length + (record.data.guests_hidden || 0);
                var jobs = (record.data.backup_jobs || []).length;
                if (!count && !jobs) {
                    return '<span style="color: #999;">' + gettext('none') + '</span>';
                }
                var running = PVE.homelab.storageRunningCount(guests);
                var parts = [];
                if (count) {
                    parts.push('<i class="fa fa-desktop"></i> ' + count +
                        (running ? ' <span style="color: #27ae60;">(' + Ext.String.format(gettext('{0} running'), running) + ')</span>' : ''));
                }
                if (jobs) {
                    parts.push('<i class="fa fa-floppy-o"></i> ' + Ext.String.format(gettext('{0} job(s)'), jobs));
                }
                var tip = [];
                if (count) {
                    tip.push(Ext.String.format(gettext('{0} guest(s), {1} running'), count, running));
                }
                if (jobs) {
                    tip.push(Ext.String.format(gettext('{0} backup job(s) with this target'), jobs));
                }
                tip.push(gettext('Click for details'));
                meta.tdAttr = 'data-qtip="' + Ext.htmlEncode(tip.join('<br>')) + '"';
                return '<span style="cursor: pointer;">' + parts.join('&nbsp;&nbsp;') + '</span>';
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
            'mountpoint', 'mounted', 'stale', 'enabled', 'problem', 'reconnect',
            'guests', 'guests_hidden', 'backup_jobs',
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
        {
            text: gettext('Show guests'),
            iconCls: 'fa fa-desktop',
            handler: 'onShowGuests',
            disabled: true,
            itemId: 'guestsBtn',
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
            style: 'padding-right: 10px; color: #888;',
        },
    ],

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function(view) {
            var me = this;

            // Update node in store URL based on current node
            me.updateNodeUrl();

            view.getStore().on('load', function() { me.loadRunning(); });
            view.getStore().load();
            me.refreshTask = PVE.homelab.startAutoRefresh(view, 30000);
        },

        // run state of all guests (native API, rights of the user) for the Guests column
        loadRunning: function() {
            var me = this;
            var view = me.getView();
            Proxmox.Utils.API2Request({
                url: '/cluster/resources',
                params: { type: 'vm' },
                method: 'GET',
                success: function(r) {
                    var map = {};
                    (r.result.data || []).forEach(function(v) {
                        map[v.vmid] = v.status;
                    });
                    PVE.homelab.storageGuestState = map;
                    if (!view.isDestroyed) {
                        view.getView().refresh();
                    }
                },
            });
        },

        onShowGuests: function() {
            var sel = this.getView().getSelection();
            if (sel && sel.length) {
                PVE.homelab.storageGuestsWindow(sel[0].data);
            }
        },

        // list of running guests on the storage for the confirm text
        runningText: function(rec) {
            var state = PVE.homelab.storageGuestState || {};
            var names = (rec.guests || []).filter(function(g) {
                return state[g.vmid] === 'running';
            }).map(function(g) {
                return Ext.htmlEncode(g.vmid + (g.name ? ' ' + g.name : ''));
            });
            if (!names.length) {
                return '';
            }
            return '<br><br><b style="color: #e67e22; font-weight: bold;">' +
                Ext.String.format(gettext('Running guests use this storage: {0}'), names.join(', ')) + '</b>';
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
            var sel = me.getView().getSelection();
            var extra = sel && sel.length ? me.runningText(sel[0].data) : '';
            Ext.Msg.confirm(
                gettext('Confirm'),
                gettext('The storage is unmounted and mounted again. VMs and containers with disks on it can hang or fail while it is away; running guests may keep using the old connection until they are restarted. Continue?') + extra,
                function(btn) {
                    if (btn === 'yes') {
                        me.doReconnect(false);
                    }
                }
            );
        },

        onForceReconnect: function() {
            var me = this;
            var sel = me.getView().getSelection();
            var extra = sel && sel.length ? me.runningText(sel[0].data) : '';
            Ext.Msg.confirm(
                gettext('Confirm'),
                gettext('Force reconnect also runs while a backup to this storage is in progress. The backup is not stopped; it will most likely fail. VMs and containers with disks on the storage can hang or fail. Continue?') + extra,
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
                var sel = view.getSelection();
                var can = !busy && sel.length && sel[0].data.reconnect;
                view.down('#reconnectBtn').setDisabled(!can);
                view.down('#forceReconnectBtn').setDisabled(!can);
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
                        Ext.htmlEncode(PVE.homelab.errText(response)) + '</span>'
                    );
                },
            });
        },
    },

    listeners: {
        selectionchange: function(sm, selections) {
            var view = this;
            var can = selections.length > 0 && !!selections[0].data.reconnect && !view.getController()?.busy;
            view.down('#reconnectBtn')?.setDisabled(!can);
            view.down('#forceReconnectBtn')?.setDisabled(!can);
            view.down('#guestsBtn')?.setDisabled(!selections.length);
        },
        cellclick: function(table, td, cellIndex, record, tr, rowIndex, e) {
            var col = table.getHeaderCt().getHeaderAtIndex(cellIndex);
            if (col && col.dataIndex === 'guests') {
                PVE.homelab.storageGuestsWindow(record.data);
            }
        },
        itemdblclick: function(grid, record) {
            PVE.homelab.storageGuestsWindow(record.data);
        },
    },
});

PVE.homelab.storageRunningCount = function(guests) {
    var state = PVE.homelab.storageGuestState || {};
    return (guests || []).filter(function(g) { return state[g.vmid] === 'running'; }).length;
};

// Window: guests and backup jobs that use one storage
PVE.homelab.storageGuestsWindow = function(rec) {
    var state = PVE.homelab.storageGuestState || {};
    var rows = (rec.guests || []).map(function(g) {
        return {
            vmid: g.vmid, name: g.name, node: g.node, type: g.type, template: g.template,
            status: g.template ? 'template' : state[g.vmid] || 'unknown',
            uses: (g.uses || []).join(', '),
        };
    });
    var jobs = rec.backup_jobs || [];
    var notes = [];
    if (rec.guests_hidden) {
        notes.push(Ext.String.format(gettext('{0} more guest(s) on this storage are not shown (no VM.Audit permission).'), rec.guests_hidden));
    }
    if (jobs.length) {
        notes.push('<b style="font-weight: bold;">' + gettext('Backup jobs with this storage as target') + ':</b> ' + jobs.map(function(j) {
            return Ext.htmlEncode(j.id) + (j.comment ? ' (' + Ext.htmlEncode(j.comment) + ')' : '') +
                (j.schedule ? ', ' + Ext.htmlEncode(j.schedule) : '') + (j.enabled ? '' : ', ' + gettext('disabled'));
        }).join('; '));
    }
    notes.push('<span style="color: #888;">' + gettext('From the current guest configurations (not snapshots). Disks, ISOs, cloud-init, hook scripts and container bind mounts below the storage path count.') + '</span>');
    Ext.create('Ext.window.Window', {
        title: Ext.String.format(gettext('Guests on storage {0}'), Ext.htmlEncode(rec.storage)),
        width: 820,
        height: 460,
        modal: true,
        layout: { type: 'vbox', align: 'stretch' },
        items: [
            {
                xtype: 'grid',
                flex: 1,
                emptyText: gettext('No guest uses this storage.'),
                store: {
                    fields: ['vmid', 'name', 'node', 'type', 'status', 'uses', 'template'],
                    data: rows,
                    sorters: [{ property: 'vmid', direction: 'ASC' }],
                },
                columns: [
                    { text: 'ID', dataIndex: 'vmid', width: 70 },
                    {
                        text: gettext('Name'), dataIndex: 'name', flex: 1,
                        renderer: function(v, m, r) {
                            var icon = r.data.type === 'qemu' ? 'fa-desktop' : 'fa-cube';
                            return '<i class="fa ' + icon + '"></i> ' + Ext.htmlEncode(v || '');
                        },
                    },
                    { text: gettext('Node'), dataIndex: 'node', width: 90, renderer: Ext.htmlEncode },
                    {
                        text: gettext('Status'), dataIndex: 'status', width: 90,
                        renderer: function(v) {
                            var color = v === 'running' ? '#27ae60' : '#666';
                            return '<span style="color: ' + color + ';">' + Ext.htmlEncode(v) + '</span>';
                        },
                    },
                    {
                        text: gettext('Uses'), dataIndex: 'uses', flex: 2,
                        renderer: function(v, m) {
                            m.tdAttr = 'data-qtip="' + Ext.htmlEncode(Ext.htmlEncode(v)) + '"';
                            return Ext.htmlEncode(v);
                        },
                    },
                ],
            },
            {
                xtype: 'component',
                padding: 10,
                html: notes.join('<br>'),
            },
        ],
        buttons: [{ text: gettext('Close'), handler: function() { this.up('window').close(); } }],
    }).show();
};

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
