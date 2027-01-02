/*
 * PVE HomeLab Tools - Backup Force Stop Panel
 *
 * Shows running/stuck backup tasks with the ability to force-kill them
 * and clean up leftover lock files.
 *
 * Integrates into: Node → "Backup Tasks" tab
 * API endpoints used:
 *   GET  /api2/json/nodes/{node}/homelab-tools/backup-status
 *   POST /api2/json/nodes/{node}/homelab-tools/backup-kill
 */

Ext.define('PVE.homelab.BackupForceStopPanel', {
    extend: 'Ext.grid.Panel',
    alias: 'widget.pveHomelabBackupForceStop',

    title: gettext('Backup Tasks'),
    scrollable: true,

    emptyText: '<div style="padding: 20px; text-align: center; color: #999;">' +
        '<i class="fa fa-check-circle fa-3x" style="color: #27ae60; margin-bottom: 10px;"></i><br>' +
        gettext('No active or stuck backup tasks.') +
        '</div>',

    viewConfig: {
        stripeRows: true,
        trackOver: true,
        deferEmptyText: false,
    },

    columns: [
        {
            text: gettext('VMID'),
            dataIndex: 'vmid',
            width: 80,
            renderer: function(value) {
                return value || '-';
            },
        },
        {
            text: gettext('VM Name'),
            dataIndex: 'vmname',
            flex: 1,
            renderer: function(value) {
                return value ? Ext.htmlEncode(value) : '<i>' + gettext('unknown') + '</i>';
            },
        },
        {
            text: gettext('Type'),
            dataIndex: 'vmtype',
            width: 70,
            renderer: function(value) {
                if (value === 'qemu') return 'VM';
                if (value === 'lxc') return 'CT';
                return value || '-';
            },
        },
        {
            text: gettext('Task ID'),
            dataIndex: 'upid',
            flex: 1.5,
            renderer: function(value) {
                // Show shortened UPID
                if (!value) return '-';
                // UPID:node:pid:pstart:starttime:type:id:user:
                var parts = value.split(':');
                if (parts.length >= 7) {
                    return Ext.htmlEncode(parts[1] + ':' + parts[6]); // node:task id
                }
                return Ext.htmlEncode(value);
            },
        },
        {
            text: gettext('PID'),
            dataIndex: 'pid',
            width: 80,
        },
        {
            text: gettext('Runtime'),
            dataIndex: 'starttime',
            width: 120,
            renderer: function(value) {
                if (!value) return '-';
                var start = new Date(value * 1000);
                var now = new Date();
                var diffSec = Math.floor((now - start) / 1000);

                var hours = Math.floor(diffSec / 3600);
                var mins = Math.floor((diffSec % 3600) / 60);
                var secs = diffSec % 60;

                var parts = [];
                if (hours > 0) parts.push(hours + 'h');
                if (mins > 0) parts.push(mins + 'm');
                parts.push(secs + 's');

                var text = parts.join(' ');
                // Color coding: >1h = red, >10m = orange
                if (diffSec > 3600) {
                    return '<span style="color: #e74c3c; font-weight: bold;">' + text + '</span>';
                } else if (diffSec > 600) {
                    return '<span style="color: #e67e22;">' + text + '</span>';
                }
                return text;
            },
        },
        {
            text: gettext('Status'),
            dataIndex: 'status',
            width: 120,
            renderer: function(value, meta, record) {
                if (value === 'stuck') {
                    return '<span style="color: #e74c3c; font-weight: bold;">' +
                        '<i class="fa fa-exclamation-circle"></i> ' +
                        gettext('Stuck') + '</span>';
                }
                if (value === 'running') {
                    return '<span style="color: #3498db;">' +
                        '<i class="fa fa-spinner fa-spin"></i> ' +
                        gettext('Running') + '</span>';
                }
                if (value === 'orphan-lock') {
                    return '<span style="color: #e67e22;">' +
                        '<i class="fa fa-lock"></i> ' +
                        gettext('Orphan Lock') + '</span>';
                }
                return Ext.htmlEncode(value || '-');
            },
        },
        {
            text: gettext('Lock File'),
            dataIndex: 'lockfile',
            flex: 1,
            renderer: function(value) {
                if (!value) return '-';
                return '<code style="font-size: 0.85em;">' + Ext.htmlEncode(value) + '</code>';
            },
        },
    ],

    store: {
        fields: [
            'vmid', 'vmname', 'vmtype', 'upid', 'pid',
            'starttime', 'status', 'lockfile',
        ],
        proxy: {
            type: 'proxmox',
            url: '/api2/json/nodes/localhost/homelab-tools/backup-status',
        },
        sorters: [{ property: 'starttime', direction: 'ASC' }],
    },

    tbar: [
        {
            text: gettext('Stop Task'),
            iconCls: 'fa fa-stop',
            handler: 'onStopTask',
            disabled: true,
            itemId: 'stopBtn',
            tooltip: gettext('Send SIGTERM to the backup process (graceful stop)'),
        },
        {
            text: gettext('Force Kill'),
            iconCls: 'fa fa-bolt',
            handler: 'onForceKill',
            disabled: true,
            itemId: 'forceKillBtn',
            tooltip: gettext('Send SIGKILL + clean up lock files (use if Stop fails)'),
        },
        {
            text: gettext('Clean Locks'),
            iconCls: 'fa fa-eraser',
            handler: 'onCleanLocks',
            disabled: true,
            itemId: 'cleanLocksBtn',
            tooltip: gettext('Remove orphan lock files without killing processes'),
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
            me.updateNodeUrl();
            view.getStore().load();
            me.refreshTask = PVE.homelab.startAutoRefresh(view, 10000);
        },

        updateNodeUrl: function() {
            var view = this.getView();
            var node = view.pveSelNode?.data?.node || view.nodename || 'localhost';
            var store = view.getStore();
            store.getProxy().setUrl(
                '/api2/json/nodes/' + encodeURIComponent(node) +
                '/homelab-tools/backup-status'
            );
        },

        onRefresh: function() {
            this.updateNodeUrl();
            this.getView().getStore().load();
        },

        onStopTask: function() {
            this.doKill('stop', false);
        },

        onForceKill: function() {
            var me = this;
            Ext.Msg.confirm(
                gettext('Force Kill Backup'),
                gettext('This will SIGKILL the backup process and remove lock files. ') +
                gettext('This may leave a partial/corrupted backup file. Continue?'),
                function(btn) {
                    if (btn === 'yes') {
                        me.doKill('kill', true);
                    }
                }
            );
        },

        onCleanLocks: function() {
            var me = this;
            var view = me.getView();
            var selection = view.getSelection();
            if (!selection || selection.length === 0) return;

            var record = selection[0];
            if (record.data.status !== 'orphan-lock') {
                Ext.Msg.alert(
                    gettext('Info'),
                    gettext('Lock cleanup is only available for orphan locks. ') +
                    gettext('Use Stop or Force Kill for running tasks.')
                );
                return;
            }

            me.doKill('clean-locks', false);
        },

        doKill: function(action, force) {
            var me = this;
            var view = me.getView();
            var selection = view.getSelection();

            if (!selection || selection.length === 0) return;

            var record = selection[0];
            var node = view.pveSelNode?.data?.node || view.nodename || 'localhost';
            var statusText = view.down('#statusText');

            var vmLabel = record.data.vmid
                ? 'VM/CT ' + record.data.vmid
                : 'task';

            statusText.setHtml(
                '<i class="fa fa-spinner fa-spin"></i> ' +
                Ext.String.format(
                    gettext('Stopping backup for {0}...'),
                    vmLabel
                )
            );

            var params = { action: action };

            if (record.data.upid) {
                params.upid = record.data.upid;
            }
            if (record.data.vmid) {
                params.vmid = record.data.vmid;
            }
            if (force) {
                params.force = 1;
            }

            Proxmox.Utils.API2Request({
                url: '/nodes/' + encodeURIComponent(node) +
                     '/homelab-tools/backup-kill',
                method: 'POST',
                params: params,
                success: function(response) {
                    var data = response.result.data;
                    // leftover temp files/dirs removed by "kill"
                    var filesHtml = '';
                    if (data.cleaned_files && data.cleaned_files.length) {
                        filesHtml = '<br><small>' + gettext('Removed temp files') + ':<br>' +
                            data.cleaned_files.map(function(f) {
                                return '<i class="fa fa-trash-o"></i> ' + Ext.htmlEncode(f);
                            }).join('<br>') + '</small>';
                    }
                    if (data.success) {
                        statusText.setHtml(
                            '<span style="color: #27ae60;">' +
                            '<i class="fa fa-check"></i> ' +
                            Ext.htmlEncode(data.message) + '</span>' + filesHtml
                        );
                    } else {
                        statusText.setHtml(
                            '<span style="color: #e67e22;">' +
                            '<i class="fa fa-exclamation-triangle"></i> ' +
                            Ext.htmlEncode(data.message) + '</span>' + filesHtml
                        );
                    }
                    // Refresh grid after short delay
                    Ext.defer(function() {
                        view.getStore().load();
                    }, 1500);
                },
                failure: function(response) {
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
            var hasSelection = selections.length > 0;
            var view = this;
            var record = hasSelection ? selections[0] : null;
            var isOrphan = record && record.data.status === 'orphan-lock';
            var isRunning = record && (record.data.status === 'running' || record.data.status === 'stuck');

            view.down('#stopBtn')?.setDisabled(!isRunning);
            view.down('#forceKillBtn')?.setDisabled(!isRunning);
            view.down('#cleanLocksBtn')?.setDisabled(!isOrphan);
        },
    },
});

/*
 * Registration: Add "Backup Tasks" tab to node view
 */
Ext.define('PVE.homelab.BackupForceStopTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabBackupForceStop',
            title: gettext('Backup Tasks'),
            iconCls: 'fa fa-medkit',
            itemId: 'homelab-backup',
        });
    },
});
