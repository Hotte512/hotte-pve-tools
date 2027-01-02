/*
 * Hotte Lab Tools for Proxmox VE - Scheduled Tasks
 *
 * All cron jobs of the node (system files, user crontabs, cron.daily & co.) and the
 * systemd timers. Only the crontab of root can be changed, only by root@pam and only
 * after two confirmations: preview with hints + checkbox, then a second question.
 *
 * Integrates into: Node -> "Hotte Lab Tools" -> "Scheduled Tasks"
 * API endpoints: GET cron-jobs, POST cron-job
 */

PVE.homelab.cron = {
    sources: {
        root: gettext('Crontab of root'), system: gettext('System file'),
        user: gettext('Crontab of a user'), scripts: gettext('Script directory'),
    },

    // plain words for common schedules, '' if there is no simple wording
    describe: function(s) {
        var words = {
            '@reboot': gettext('at every start of the host'), '@hourly': gettext('every hour'), '@daily': gettext('every day at 00:00'),
            '@midnight': gettext('every day at 00:00'), '@weekly': gettext('every Sunday at 00:00'),
            '@monthly': gettext('on day 1 of every month at 00:00'), '@yearly': gettext('on January 1 at 00:00'),
            '@annually': gettext('on January 1 at 00:00'), hourly: gettext('every hour'), daily: gettext('every day'),
            weekly: gettext('every week'), monthly: gettext('every month'), '* * * * *': gettext('every minute'),
        };
        if (words[s]) {
            return words[s];
        }
        var f = String(s).split(' ');
        if (f.length !== 5) {
            return '';
        }
        var num = /^\d+$/;
        var days = [gettext('Sunday'), gettext('Monday'), gettext('Tuesday'), gettext('Wednesday'), gettext('Thursday'),
            gettext('Friday'), gettext('Saturday'), gettext('Sunday')];
        var rest = f[2] + f[3] + f[4];
        var step = /^\*\/(\d+)$/.exec(f[0]);
        if (step && f[1] === '*' && rest === '***') {
            return Ext.String.format(gettext('every {0} minutes'), step[1]);
        }
        if (!num.test(f[0])) {
            return '';
        }
        if (f[1] === '*' && rest === '***') {
            return Ext.String.format(gettext('every hour at minute {0}'), f[0]);
        }
        if (!num.test(f[1])) {
            return '';
        }
        var at = Ext.String.leftPad(f[1], 2, '0') + ':' + Ext.String.leftPad(f[0], 2, '0');
        if (rest === '***') {
            return Ext.String.format(gettext('every day at {0}'), at);
        }
        if (f[2] === '*' && f[3] === '*' && /^[0-7]$/.test(f[4])) {
            return Ext.String.format(gettext('every {0} at {1}'), days[f[4]], at);
        }
        if (num.test(f[2]) && f[3] === '*' && f[4] === '*') {
            return Ext.String.format(gettext('on day {0} of every month at {1}'), f[2], at);
        }
        return '';
    },
};

Ext.define('PVE.homelab.ScheduledTasksPanel', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabScheduledTasks',

    layout: { type: 'vbox', align: 'stretch' },
    scrollable: 'y',

    tbar: [
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '-',
        { text: gettext('Add'), itemId: 'addBtn', iconCls: 'fa fa-plus-circle', disabled: true, handler: 'onAdd' },
        { text: gettext('Edit'), itemId: 'editBtn', iconCls: 'fa fa-pencil', disabled: true, handler: 'onEdit' },
        { text: gettext('Disable'), itemId: 'toggleBtn', iconCls: 'fa fa-pause', disabled: true, handler: 'onToggle' },
        { text: gettext('Remove'), itemId: 'removeBtn', iconCls: 'fa fa-trash-o', disabled: true, handler: 'onRemove' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
    ],

    items: [
        { xtype: 'component', itemId: 'info', padding: '0 15 10 15', html: '' },
        {
            xtype: 'grid',
            itemId: 'jobs',
            title: gettext('Cron jobs'),
            flex: 3,
            minHeight: 280,
            viewConfig: {
                stripeRows: true,
                deferEmptyText: false,
                getRowClass: function(r) { return r.data.enabled ? '' : 'x-item-disabled-text'; },
            },
            emptyText: gettext('No cron jobs.'),
            store: {
                fields: ['source', 'file', 'line', 'schedule', 'user', 'command', 'hidden', 'enabled', 'editable', 'description', 'next', 'note'],
                data: [],
            },
            columns: [
                {
                    text: gettext('Enabled'), dataIndex: 'enabled', width: 80, align: 'center',
                    renderer: function(v) {
                        return v ? '<i class="fa fa-check" style="color: #27ae60;"></i>' : '<i class="fa fa-pause" style="color: #999;"></i>';
                    },
                },
                {
                    text: gettext('Schedule'), dataIndex: 'schedule', width: 230,
                    renderer: function(v) {
                        var d = PVE.homelab.cron.describe(v);
                        return Ext.htmlEncode(v) + (d ? '<br><span style="color: #888;">' + Ext.htmlEncode(d) + '</span>' : '');
                    },
                },
                {
                    text: gettext('Next run'), dataIndex: 'next', width: 150,
                    renderer: function(v) { return v ? Ext.htmlEncode(PVE.homelab.formatTime(v)) : '<span style="color: #999;">-</span>'; },
                },
                { text: gettext('User'), dataIndex: 'user', width: 90, renderer: Ext.htmlEncode },
                {
                    text: gettext('Command'), dataIndex: 'command', flex: 1, minWidth: 250,
                    renderer: function(v, meta, r) {
                        if (r.data.hidden) {
                            return '<span style="color: #999;">' + Ext.htmlEncode(gettext('only visible to root@pam')) + '</span>';
                        }
                        meta.tdAttr = 'data-qtip="' + Ext.htmlEncode(Ext.htmlEncode(v)) + '"';
                        return '<span style="font-family: monospace;">' + Ext.htmlEncode(v) + '</span>' +
                            (r.data.description ? '<br><span style="color: #888;">' + Ext.htmlEncode(r.data.description) + '</span>' : '') +
                            (r.data.note ? '<br><span style="color: #e67e22;">' + Ext.htmlEncode(r.data.note) + '</span>' : '');
                    },
                },
                {
                    text: gettext('Source'), dataIndex: 'file', width: 220,
                    renderer: function(v, meta, r) {
                        return (r.data.editable ? '' : '<i class="fa fa-lock" style="color: #999;"></i> ') + Ext.htmlEncode(v) +
                            '<br><span style="color: #888;">' + Ext.htmlEncode(PVE.homelab.cron.sources[r.data.source] || '') + '</span>';
                    },
                },
            ],
            listeners: {
                selectionchange: 'updateButtons',
                itemdblclick: 'onEdit',
            },
        },
        {
            xtype: 'grid',
            itemId: 'timers',
            title: gettext('systemd timers (read-only)'),
            flex: 2,
            minHeight: 200,
            viewConfig: { stripeRows: true },
            store: { fields: ['unit', 'activates', 'next', 'last'], data: [] },
            columns: [
                { text: gettext('Timer'), dataIndex: 'unit', flex: 1, renderer: Ext.htmlEncode },
                { text: gettext('Starts'), dataIndex: 'activates', flex: 1, renderer: Ext.htmlEncode },
                { text: gettext('Next run'), dataIndex: 'next', width: 160, renderer: function(v) { return v ? Ext.htmlEncode(PVE.homelab.formatTime(v)) : '-'; } },
                { text: gettext('Last run'), dataIndex: 'last', width: 160, renderer: function(v) { return v ? Ext.htmlEncode(PVE.homelab.formatTime(v)) : '-'; } },
            ],
        },
    ],

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function() {
            this.load();
        },

        load: function() {
            var me = this;
            var view = me.getView();
            view.down('#statusBar').setHtml('<i class="fa fa-spinner fa-spin"></i> ' + Ext.htmlEncode(gettext('Loading...')));
            Proxmox.Utils.API2Request({
                url: PVE.homelab.api(view, 'cron-jobs'),
                method: 'GET',
                success: function(response) {
                    if (view.destroyed) { return; }
                    var d = response.result.data;
                    me.data = d;
                    PVE.homelab.gridFailed(view.down('#jobs'), false);
                    view.down('#jobs').getStore().loadData(d.jobs || []);
                    view.down('#timers').getStore().loadData(d.timers || []);
                    var html = PVE.homelab.hint(d.can_edit
                        ? gettext('You can change the crontab of root here. All other entries (lock) belong to the system, packages or other users and are only shown. Backup jobs of guests are under Datacenter - Backup.')
                        : gettext('Read-only: only root@pam can change cron jobs, because their commands run as root. Backup jobs of guests are under Datacenter - Backup.'), 'info');
                    if (!d.cron_active) {
                        html += PVE.homelab.hint(gettext('The cron service is not running: no cron job is started.'), 'error');
                    }
                    (d.errors || []).forEach(function(e) { html += PVE.homelab.hint(e, 'warn'); });
                    view.down('#info').setHtml(html);
                    view.down('#statusBar').setHtml('');
                    view.updateLayout();
                    me.updateButtons();
                },
                failure: function(response) {
                    if (!view.destroyed) {
                        PVE.homelab.gridFailed(view.down('#jobs'), true);
                        view.down('#statusBar').setHtml('');
                        // above the table: long messages are cut off in the toolbar
                        view.down('#info').setHtml(PVE.homelab.hint(PVE.homelab.errText(response), 'error'));
                        view.updateLayout();
                    }
                },
            });
        },

        onRefresh: function() {
            this.load();
        },

        selected: function() {
            var sel = this.getView().down('#jobs').getSelection();
            return sel.length && sel[0].data.editable && this.data && this.data.can_edit ? sel[0].data : null;
        },

        updateButtons: function() {
            var view = this.getView();
            var job = this.selected();
            view.down('#addBtn').setDisabled(!(this.data && this.data.can_edit));
            ['#editBtn', '#toggleBtn', '#removeBtn'].forEach(function(q) { view.down(q).setDisabled(!job); });
            var off = job && !job.enabled;
            view.down('#toggleBtn').setText(off ? gettext('Enable') : gettext('Disable'));
            view.down('#toggleBtn').setIconCls(off ? 'fa fa-play' : 'fa fa-pause');
        },

        onAdd: function() {
            this.editWindow(null);
        },

        onEdit: function() {
            var job = this.selected();
            if (job) {
                this.editWindow(job);
            }
        },

        onToggle: function() {
            var job = this.selected();
            if (job) {
                this.change({ action: job.enabled ? 'disable' : 'enable', line: job.line });
            }
        },

        onRemove: function() {
            var job = this.selected();
            if (job) {
                this.change({ action: 'delete', line: job.line });
            }
        },

        editWindow: function(job) {
            var me = this;
            var describe = function(field) {
                var win = field.up('window');
                var text = PVE.homelab.cron.describe(Ext.String.trim(field.getValue() || '').replace(/\s+/g, ' '));
                win.down('#words').setHtml('<div style="margin: 0 0 10px 155px; color: #888;">' + Ext.htmlEncode(text ||
                    gettext('minute hour day month weekday - the preview shows the next runs')) + '</div>');
            };
            var items = [
                {
                    xtype: 'component', margin: '0 0 12 0',
                    html: PVE.homelab.hint(gettext('The command runs unattended as root on this host. A mistake can delete data or stop guests. Try the command in the shell first.'), 'warn'),
                },
                {
                    xtype: 'combobox', name: 'schedule', fieldLabel: gettext('Schedule'), allowBlank: false, maxLength: 200,
                    value: job ? job.schedule : '0 3 * * *', editable: true, forceSelection: false, queryMode: 'local',
                    displayField: 'value', valueField: 'value', autoSelect: false, typeAhead: false,
                    store: {
                        fields: ['value', 'label'],
                        data: ['*/15 * * * *', '0 * * * *', '0 3 * * *', '0 3 * * 0', '0 3 1 * *', '@reboot'].map(function(v) {
                            return { value: v, label: PVE.homelab.cron.describe(v) };
                        }),
                    },
                    listConfig: { getInnerTpl: function() { return '<b>{value:htmlEncode}</b> &nbsp; {label:htmlEncode}'; } },
                    listeners: { change: describe, afterrender: describe },
                },
                { xtype: 'component', itemId: 'words', html: '' },
                {
                    xtype: 'textfield', name: 'command', fieldLabel: gettext('Command'), allowBlank: false, maxLength: 900,
                    value: job ? job.command : '', fieldStyle: 'font-family: monospace;',
                    emptyText: '/usr/local/bin/my-script.sh >/dev/null 2>&1',
                },
            ];
            if (!job) {
                items.push({ xtype: 'textfield', name: 'comment', fieldLabel: gettext('Comment'), maxLength: 200 });
            }
            PVE.homelab.formWindow(job ? gettext('Edit cron job') : gettext('Add cron job'), 700, items, gettext('Preview'), function(values, win) {
                me.change(Ext.apply({ action: job ? 'update' : 'add' }, job ? { line: job.line } : {}, values), win);
            });
        },

        // preview -> window with hints and checkbox -> second question -> save
        change: function(params, formWin) {
            var me = this;
            var view = me.getView();
            var url = PVE.homelab.api(view, 'cron-job');
            params.digest = me.data.digest;
            if (formWin) {
                formWin.mask(gettext('Please wait...'));
            }
            PVE.homelab.request({
                url: url,
                params: Ext.apply({ preview: 1 }, params),
                failure: function() {
                    if (formWin && !formWin.destroyed) { formWin.unmask(); }
                },
                success: function(p) {
                    if (formWin && !formWin.destroyed) { formWin.unmask(); }
                    var lines = (p.removed || []).map(function(l) { return '- ' + l; })
                        .concat((p.added || []).map(function(l) { return '+ ' + l; }));
                    if ((p.next || []).length) {
                        lines.push('', gettext('Next runs') + ': ' + p.next.map(PVE.homelab.formatTime).join(',  '));
                    }
                    var hints = p.hints || [];
                    var danger = hints.some(function(h) { return h.level === 'error'; });
                    var win = PVE.homelab.previewWindow({
                        title: gettext('Preview: crontab of root'),
                        intro: gettext('Nothing has been changed yet. These lines will change:'),
                        lines: lines,
                        forceLabel: gettext('I have checked the command and the schedule. It runs as root without asking.'),
                        // a dangerous command needs more than a click
                        confirmWord: danger ? 'root' : undefined,
                        applyText: gettext('Continue'),
                        onApply: function(w) {
                            var remove = params.action === 'delete';
                            Ext.Msg.show({
                                title: gettext('Confirm'),
                                icon: Ext.Msg.WARNING,
                                buttons: Ext.Msg.YESNO,
                                defaultFocus: 'no',
                                msg: Ext.htmlEncode(remove ? gettext('Really delete this job from the crontab of root?')
                                    : gettext('Really change the crontab of root on this node?')) + '<br><br>' +
                                    Ext.htmlEncode(gettext('A backup of the old crontab is kept in') + ' ' + me.data.backup_dir),
                                fn: function(btn) {
                                    if (btn !== 'yes') { return; }
                                    PVE.homelab.request({
                                        url: url, win: w, params: params,
                                        success: function() {
                                            if (formWin && !formWin.destroyed) { formWin.close(); }
                                            Ext.toast(Ext.htmlEncode(gettext('Crontab saved.')));
                                            me.load();
                                        },
                                    });
                                },
                            });
                        },
                    });
                    if (hints.length) {
                        win.insert(2, { xtype: 'component', html: hints.map(function(h) { return PVE.homelab.hint(h.text, h.level); }).join('') });
                    }
                },
            });
        },
    },
});

Ext.define('PVE.homelab.ScheduledTasksTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabScheduledTasks',
            title: gettext('Scheduled Tasks'),
            iconCls: 'fa fa-clock-o',
            itemId: 'homelab-cron',
        });
    },
});
