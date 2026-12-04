/*
 * Hotte Lab Tools for Proxmox VE - Backup Coverage
 *
 * Which guests have no backup job, were never backed up or only long ago?
 * GUI only: uses the native PVE API with the rights of the logged-in user
 * (no plugin endpoint):
 *   GET /cluster/resources?type=vm               guests
 *   GET /cluster/backup-info/not-backed-up       guests in no backup job (fallback)
 *   GET /cluster/backup + /{id}/included_volumes guests per job, to tell enabled from disabled jobs
 *   GET /cluster/resources?type=storage          storages with content "backup"
 *   GET /nodes/{node}/storage/{id}/content?content=backup   backups per storage
 *
 * Integrates into: Node -> "Backup Coverage" tab
 */

Ext.define('PVE.homelab.BackupCoveragePanel', {
    extend: 'Ext.grid.Panel',
    alias: 'widget.pveHomelabBackupCoverage',

    title: gettext('Backup coverage'),

    viewConfig: { stripeRows: true, deferEmptyText: false },
    emptyText: gettext('No guests found.'),

    store: {
        fields: ['vmid', 'name', 'type', 'node', 'status', 'template', 'in_job', 'last', 'age', 'count',
            'storages', 'verify', 'state', 'state_order'],
        sorters: [{ property: 'state_order', direction: 'ASC' }, { property: 'vmid', direction: 'ASC' }],
        data: [],
    },

    columns: [
        {
            text: gettext('State'), dataIndex: 'state', width: 150,
            renderer: function(v, meta, rec) {
                var map = {
                    nojob: ['#e74c3c', 'fa-times-circle', gettext('No backup job')],
                    disabled: ['#e74c3c', 'fa-pause-circle', gettext('Job disabled')],
                    never: ['#e74c3c', 'fa-times-circle', gettext('Never backed up')],
                    old: ['#e67e22', 'fa-exclamation-triangle', gettext('Last backup too old')],
                    ok: ['#27ae60', 'fa-check-circle', gettext('OK')],
                    template: ['#888', 'fa-file-o', gettext('Template')],
                };
                var s = map[v] || ['#888', 'fa-question-circle', v];
                if (v === 'nojob' || v === 'never' || v === 'disabled') { meta.tdStyle = 'background: #ffeaea;'; }
                return '<span style="color: ' + s[0] + ';"><i class="fa fa-fw ' + s[1] + '"></i> ' + Ext.htmlEncode(s[2]) + '</span>';
            },
        },
        { text: 'ID', dataIndex: 'vmid', width: 70 },
        { text: gettext('Name'), dataIndex: 'name', flex: 1, renderer: Ext.htmlEncode },
        { text: gettext('Type'), dataIndex: 'type', width: 60, renderer: function(v) { return v === 'qemu' ? 'VM' : 'CT'; } },
        { text: gettext('Node'), dataIndex: 'node', width: 90, renderer: Ext.htmlEncode },
        { text: gettext('Status'), dataIndex: 'status', width: 80, renderer: Ext.htmlEncode },
        {
            text: gettext('In backup job'), dataIndex: 'in_job', width: 100,
            renderer: function(v) {
                if (v === null || v === undefined) { return '?'; }
                if (v === 'disabled') { return '<span style="color: #e74c3c;">' + gettext('only disabled') + '</span>'; }
                return v ? gettext('Yes') : '<span style="color: #e74c3c;">' + gettext('No') + '</span>';
            },
        },
        {
            text: gettext('Last backup'), dataIndex: 'last', width: 145,
            renderer: function(v) { return v ? PVE.homelab.formatTime(v) : '-'; },
        },
        {
            text: gettext('Age'), dataIndex: 'age', width: 80,
            renderer: function(v) {
                if (v === null || v === undefined) { return '-'; }
                if (v < 86400) { return Math.max(1, Math.round(v / 3600)) + ' h'; }
                return Math.floor(v / 86400) + ' d';
            },
        },
        { text: gettext('Backups'), dataIndex: 'count', width: 75 },
        { text: gettext('Storages'), dataIndex: 'storages', flex: 1, renderer: Ext.htmlEncode },
        {
            text: gettext('Verified (last)'), dataIndex: 'verify', width: 105,
            renderer: function(v) {
                if (!v) { return '-'; }
                return v === 'ok' ? '<span style="color: #27ae60;">ok</span>'
                    : '<span style="color: #e74c3c;">' + Ext.htmlEncode(v) + '</span>';
            },
        },
    ],

    tbar: [
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '-',
        {
            xtype: 'combobox',
            itemId: 'maxAge',
            fieldLabel: gettext('Warn if older than'),
            labelWidth: 115,
            width: 210,
            editable: false,
            queryMode: 'local',
            store: [[1, '1 ' + gettext('day')], [2, '2 ' + gettext('days')], [3, '3 ' + gettext('days')],
                [7, '7 ' + gettext('days')], [14, '14 ' + gettext('days')], [31, '31 ' + gettext('days')]],
            value: 2,
            listeners: { select: 'onMaxAge' },
        },
        {
            xtype: 'checkbox',
            itemId: 'thisNode',
            boxLabel: gettext('Only guests on this node'),
            margin: '0 0 0 10',
            listeners: { change: 'applyData' },
        },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #666;' },
    ],

    dockedItems: [
        { xtype: 'component', dock: 'top', itemId: 'summary', padding: '5 15 0 15', html: '' },
    ],

    controller: {
        xclass: 'Ext.app.ViewController',

        stateKey: 'pve-homelab-backup-coverage-days',

        init: function(view) {
            var days = parseInt(Ext.state.Manager.get(this.stateKey), 10);
            if (days > 0) { view.down('#maxAge').setValue(days); }
            this.load();
        },

        get: function(url, params) {
            return new Promise(function(resolve, reject) {
                Proxmox.Utils.API2Request({
                    url: url,
                    method: 'GET',
                    params: params || {},
                    timeout: 60000,
                    success: function(response) { resolve(response.result.data); },
                    // plain text: hint() and resultHtml() encode themselves
                    failure: function(response) {
                        reject(Ext.String.htmlDecode(Ext.util.Format.stripTags(response.htmlStatus || '')) || gettext('Error'));
                    },
                });
            });
        },

        load: function() {
            var me = this;
            var view = me.getView();
            var status = view.down('#statusBar');
            status.setHtml('<i class="fa fa-spinner fa-spin"></i> ' + gettext('Loading...'));
            me.data = null;

            Promise.all([
                me.get('/cluster/resources', { type: 'vm' }),
                me.get('/cluster/backup-info/not-backed-up').catch(function(err) { return { error: err }; }),
                me.get('/cluster/resources', { type: 'storage' }),
                me.loadJobs(),
            ]).then(function(res) {
                var jobs = res[3];
                var guests = res[0] || [];
                var notBacked = res[1];
                // one request per backup storage; shared storages only once (first node that has it available)
                var targets = [];
                var seen = {};
                (res[2] || []).forEach(function(s) {
                    if (!s.content || s.content.split(',').indexOf('backup') === -1 || s.status !== 'available') {
                        return;
                    }
                    var key = s.shared ? s.storage : s.storage + '@' + s.node;
                    if (seen[key]) { return; }
                    seen[key] = 1;
                    targets.push(s);
                });
                status.setHtml('<i class="fa fa-spinner fa-spin"></i> ' +
                    Ext.String.format(gettext('Reading {0} backup storage(s)...'), targets.length));
                return Promise.all(targets.map(function(s) {
                    var url = '/nodes/' + encodeURIComponent(s.node) + '/storage/' + encodeURIComponent(s.storage) + '/content';
                    return me.get(url, { content: 'backup' }).then(function(list) {
                        return { storage: s.storage, node: s.node, shared: s.shared, list: list || [] };
                    }, function(err) {
                        return { storage: s.storage, node: s.node, shared: s.shared, error: err };
                    });
                })).then(function(storages) {
                    if (view.destroyed) { return; }
                    me.data = { guests: guests, notBacked: notBacked, jobs: jobs, storages: storages, at: Date.now() / 1000 };
                    me.applyData();
                    status.setHtml(Ext.String.format(gettext('As of {0}'), Ext.Date.format(new Date(), 'H:i:s')));
                });
            }).catch(function(err) {
                if (view.destroyed) { return; }
                status.setHtml(PVE.homelab.resultHtml(false, err));
            });
        },

        // vmid -> 'enabled' | 'disabled' from the backup jobs; null if the jobs cannot be read
        // (GET /cluster/backup needs Sys.Audit on /): then only "not backed up" from PVE is used
        loadJobs: function() {
            var me = this;
            return me.get('/cluster/backup').then(function(jobs) {
                return Promise.all((jobs || []).filter(function(j) { return !j.type || j.type === 'vzdump'; }).map(function(j) {
                    return me.get('/cluster/backup/' + encodeURIComponent(j.id) + '/included_volumes').then(function(inc) {
                        return { enabled: j.enabled === undefined || !!Number(j.enabled), guests: (inc && inc.children) || [] };
                    });
                })).then(function(list) {
                    var map = {};
                    list.forEach(function(j) {
                        j.guests.forEach(function(g) {
                            if (g.id === undefined) { return; }
                            if (j.enabled) { map[g.id] = 'enabled'; } else if (!map[g.id]) { map[g.id] = 'disabled'; }
                        });
                    });
                    return map;
                });
            }).catch(function() { return null; });
        },

        applyData: function() {
            var me = this;
            var view = me.getView();
            if (!me.data) { return; }
            var d = me.data;
            var maxAge = (view.down('#maxAge').getValue() || 2) * 86400;
            var onlyNode = view.down('#thisNode').getValue();
            var node = PVE.homelab.getNode(view);

            // newest backup per VMID over all storages
            var backups = {};
            var storageErrors = [];
            d.storages.forEach(function(s) {
                if (s.error) {
                    storageErrors.push(s.storage + (s.shared ? '' : ' (' + s.node + ')') + ': ' + s.error);
                    return;
                }
                s.list.forEach(function(b) {
                    if (b.vmid === undefined || b.vmid === null) { return; }
                    var e = backups[b.vmid] = backups[b.vmid] || { last: 0, count: 0, storages: {}, verify: null, subtype: null };
                    e.count++;
                    e.storages[s.storage] = 1;
                    if ((b.ctime || 0) > e.last) {
                        e.last = b.ctime || 0;
                        e.verify = b.verification ? b.verification.state : null;
                        e.subtype = b.subtype || null;
                    }
                });
            });

            var noJob = {};
            var noJobKnown = !(d.notBacked && d.notBacked.error);
            if (noJobKnown) {
                (d.notBacked || []).forEach(function(g) { noJob[g.vmid] = 1; });
            }

            var order = { nojob: 0, disabled: 1, never: 2, old: 3, ok: 4, template: 5 };
            var counts = { nojob: 0, disabled: 0, never: 0, old: 0, ok: 0, template: 0 };
            var known = {};
            var rows = [];
            d.guests.forEach(function(g) {
                if (g.vmid === undefined) { return; }
                known[g.vmid] = 1;
                if (onlyNode && g.node !== node) { return; }
                var b = backups[g.vmid];
                // a backup of another guest type with the same VMID (VMID reused) does not count
                if (b && b.subtype && b.subtype !== g.type) { b = null; }
                var age = b && b.last ? Math.max(0, d.at - b.last) : null;
                // in a job: from the job list (knows disabled jobs), else from PVE's "not backed up"
                var inJob = null;
                if (d.jobs) {
                    inJob = d.jobs[g.vmid] === 'enabled' ? true : (d.jobs[g.vmid] === 'disabled' ? 'disabled' : false);
                } else if (noJobKnown) {
                    inJob = !noJob[g.vmid];
                }
                var state;
                if (g.template) {
                    state = 'template';
                } else if (inJob === false) {
                    state = 'nojob';
                } else if (inJob === 'disabled') {
                    state = 'disabled';
                } else if (!b) {
                    state = 'never';
                } else if (age > maxAge) {
                    state = 'old';
                } else {
                    state = 'ok';
                }
                counts[state]++;
                rows.push({
                    vmid: g.vmid, name: g.name || '', type: g.type, node: g.node, status: g.status,
                    template: !!g.template, in_job: inJob,
                    last: b ? b.last : null, age: age, count: b ? b.count : 0,
                    storages: b ? Object.keys(b.storages).sort().join(', ') : '',
                    verify: b ? b.verify : null, state: state, state_order: order[state],
                });
            });
            view.getStore().loadData(rows);

            var orphans = Object.keys(backups).filter(function(id) { return !known[id]; });
            var html = [];
            var parts = [
                Ext.String.format(gettext('{0} guests'), rows.length),
                '<span style="color: #e74c3c;">' + Ext.String.format(gettext('{0} without backup job'), counts.nojob) + '</span>',
                '<span style="color: #e74c3c;">' + Ext.String.format(gettext('{0} only in disabled jobs'), counts.disabled) + '</span>',
                '<span style="color: #e74c3c;">' + Ext.String.format(gettext('{0} never backed up'), counts.never) + '</span>',
                '<span style="color: #e67e22;">' + Ext.String.format(gettext('{0} older than {1} days'), counts.old, maxAge / 86400) + '</span>',
                '<span style="color: #27ae60;">' + Ext.String.format(gettext('{0} OK'), counts.ok) + '</span>',
            ];
            html.push('<div style="margin-bottom: 6px;"><b>' + parts.join(' &middot; ') + '</b></div>');
            if (!noJobKnown && !d.jobs) {
                html.push(PVE.homelab.hint(gettext('Could not read which guests are in a backup job') + ': ' +
                    d.notBacked.error, 'warn'));
            }
            if (storageErrors.length) {
                html.push(PVE.homelab.hint(gettext('Some backup storages could not be read; their backups are not counted:') +
                    ' ' + storageErrors.join('; '), 'warn'));
            }
            if (orphans.length) {
                html.push(PVE.homelab.hint(Ext.String.format(
                    gettext('Backups of {0} guest ID(s) that no longer exist (or that you cannot see): {1}'),
                    orphans.length, orphans.sort(function(a, b) { return a - b; }).join(', ')), 'info'));
            }
            html.push(PVE.homelab.hint(gettext('Counted are the backups in the storages, also manual ones. "In backup job" comes from Datacenter -> Backup. Only guests and storages you have rights for are shown.'), 'info'));
            view.down('#summary').setHtml(html.join(''));
        },

        onMaxAge: function(field) {
            Ext.state.Manager.set(this.stateKey, field.getValue());
            this.applyData();
        },

        onRefresh: function() {
            this.load();
        },
    },
});

Ext.define('PVE.homelab.BackupCoverageTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabBackupCoverage',
            title: gettext('Backup Coverage'),
            iconCls: 'fa fa-calendar-check-o',
            itemId: 'homelab-backup-coverage',
            requiredCaps: ['vms', 'VM.Audit'],
        });
    },
});
