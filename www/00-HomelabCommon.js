/*
 * PVE HomeLab Tools - shared helpers
 *
 * Must be loaded before all other homelab-tools scripts (the installer
 * includes www/*.js in glob order, the "00-" prefix guarantees that).
 */
Ext.ns('PVE.homelab');

PVE.homelab.version = '0.9.0'; // keep in sync with install.sh PLUGIN_VERSION
PVE.homelab.groupId = 'homelab';

/*
 * Parent entry "Hotte Lab Tools" in the node menu; all plugin tabs are
 * inserted below it (insertNodes() "groups"). Selecting it shows a short overview.
 */
Ext.define('PVE.homelab.Overview', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabOverview',
    scrollable: true,
    bodyPadding: 15,

    initComponent: function() {
        var me = this;
        var tabs = [
            ['fa-hdd-o', gettext('Network Storage'), gettext('Status and reconnect of NFS/CIFS storages')],
            ['fa-archive', gettext('Backup Tasks'), gettext('Stop hanging backups, remove stale locks')],
            ['fa-cube', gettext('Single Node'), gettext('Cluster/quorum status, HA services on/off')],
            ['fa-shield', gettext('Simple Firewall'), gettext('Firewall presets for cluster or node')],
            ['fa-exchange', gettext('Reverse Proxy'), gettext('NPMplus LXC, proxy hosts, route + certificate for this node')],
            ['fa-floppy-o', gettext('Host Backup'), gettext('Back up host files to a Proxmox Backup Server')],
            ['fa-random', gettext('Port Forwarding'), gettext('DNAT, masquerading, hairpin NAT, IPv6')],
            ['fa-sitemap', gettext('Network Wizard'), gettext('Routed/NAT setup for hosted servers (e.g. Hetzner)')],
            ['fa-list', gettext('IP Overview'), gettext('IPs of all guests and of the host')],
            ['fa-heartbeat', gettext('Disk Health'), gettext('SMART and ZFS status')],
            ['fa-certificate', gettext('Certificates'), gettext('Expiry of node and NPMplus certificates')],
        ];
        var rows = tabs.map(function(t) {
            return '<tr><td style="padding: 4px 10px 4px 0;"><i class="fa fa-fw ' + t[0] + '"></i> <b>' +
                Ext.htmlEncode(t[1]) + '</b></td><td style="padding: 4px 0;">' + Ext.htmlEncode(t[2]) + '</td></tr>';
        });
        me.items = [
            {
                xtype: 'component',
                html: '<h2 style="margin-top: 0;">Hotte Lab Tools for Proxmox VE</h2>' +
                    '<p>' + gettext('The tools are listed below this entry in the menu.') + '</p>',
            },
            {
                xtype: 'container',
                itemId: 'update',
                layout: { type: 'hbox', align: 'middle' },
                style: 'background: #f8f9fa; border-radius: 8px; padding: 10px; margin-bottom: 15px;',
                items: [
                    { xtype: 'component', itemId: 'updateStatus', flex: 1, html: '' },
                    {
                        xtype: 'button',
                        itemId: 'checkBtn',
                        text: gettext('Check now'),
                        iconCls: 'fa fa-refresh',
                        margin: '0 5 0 10',
                        handler: function() { me.loadUpdate(true); },
                    },
                    {
                        xtype: 'button',
                        itemId: 'updateBtn',
                        text: gettext('Update'),
                        iconCls: 'fa fa-download',
                        disabled: true,
                        handler: function() { me.runUpdate(); },
                    },
                ],
            },
            {
                xtype: 'component',
                html: '<table>' + rows.join('') + '</table>' +
                    '<p style="margin-top: 15px; color: #888;">' +
                    gettext('Independent project, not affiliated with Proxmox Server Solutions GmbH.') + '</p>',
            },
        ];
        me.callParent();
        me.on('afterrender', function() { me.loadUpdate(false); });
    },

    // Show the update state (data = result of GET plugin-update, or null if the call failed)
    showUpdate: function(data) {
        var me = this;
        var node = PVE.homelab.getNode(me);
        var installed = data?.installed || PVE.homelab.version;
        var badge, canUpdate = false;
        var extra = '';

        if (!data || data.error || !data.latest) {
            badge = '<span style="color: #888;"><i class="fa fa-question-circle"></i> ' +
                gettext('Check not possible (repository not reachable)') + '</span>';
        } else if (data.update_available) {
            canUpdate = data.install_method === 'deb' && Proxmox.UserName === 'root@pam';
            badge = '<span style="color: #e67e22; font-weight: bold;"><i class="fa fa-arrow-circle-up"></i> ' +
                Ext.String.format(gettext('Update {0} available'), Ext.htmlEncode(data.latest)) + '</span>';
            if (/^https:\/\/github\.com\//.test(data.release_url || '')) {
                badge += ' &middot; <a href="' + Ext.htmlEncode(data.release_url) +
                    '" target="_blank" rel="noopener noreferrer">' + gettext('Release notes') + '</a>';
            }
            if (data.install_method !== 'deb') {
                extra = gettext('Installed with install.sh: automatic update is only available for the .deb package. Download the new version and run install.sh again.');
            } else if (Proxmox.UserName !== 'root@pam') {
                extra = gettext('Only root@pam can install the update.');
            }
        } else {
            badge = '<span style="color: #27ae60;"><i class="fa fa-check-circle"></i> ' +
                gettext('Up to date') + '</span>';
        }

        var html = '<b>' + gettext('Installed version') + ':</b> ' + Ext.htmlEncode(installed) + ' &nbsp; ' + badge;
        if (data && data.checked_at) {
            html += ' <span style="color: #888;">(' + gettext('checked') + ' ' +
                Ext.htmlEncode(PVE.homelab.formatTime(data.checked_at)) + ')</span>';
        }
        if (extra) {
            html += '<br><span style="color: #888;">' + Ext.htmlEncode(extra) + '</span>';
        }
        html += '<br><span style="color: #888;">' + Ext.htmlEncode(Ext.String.format(
            gettext('An update applies only to node {0}. In a cluster, update every node separately.'), node)) + '</span>';

        me.down('#updateStatus').setHtml(html);
        me.down('#updateBtn').setDisabled(!canUpdate);
        me.latestVersion = data?.latest;
    },

    loadUpdate: function(force) {
        var me = this;
        var checkBtn = me.down('#checkBtn');
        me.down('#updateStatus').setHtml('<i class="fa fa-spinner fa-spin"></i> ' + gettext('Checking for updates...'));
        checkBtn.setDisabled(true);
        Proxmox.Utils.API2Request({
            url: PVE.homelab.api(me, 'plugin-update'),
            method: 'GET',
            params: force ? { force: 1 } : {},
            timeout: 45000,
            // no error popups: an unreachable repository is a normal state
            success: function(response) {
                if (me.destroyed) { return; }
                checkBtn.setDisabled(false);
                me.showUpdate(response.result.data);
            },
            failure: function() {
                if (me.destroyed) { return; }
                checkBtn.setDisabled(false);
                me.showUpdate(null);
            },
        });
    },

    runUpdate: function() {
        var me = this;
        var node = PVE.homelab.getNode(me);
        Ext.Msg.confirm(
            gettext('Update'),
            Ext.String.format(
                gettext('Install Hotte Lab Tools {0} on node {1}? pvedaemon and pveproxy are restarted briefly. Other cluster nodes are not changed.'),
                Ext.htmlEncode(me.latestVersion || ''), Ext.htmlEncode(node)),
            function(btn) {
                if (btn !== 'yes') {
                    return;
                }
                PVE.homelab.request({
                    url: PVE.homelab.api(me, 'plugin-update'),
                    method: 'POST',
                    timeout: 60000,
                    success: function(upid) {
                        PVE.homelab.showTask(upid, function() {
                            if (me.destroyed) { return; }
                            me.loadUpdate(false);
                            Ext.Msg.alert(gettext('Update'),
                                gettext('If the task finished successfully, reload the browser now (Ctrl+Shift+R) to load the new GUI.'));
                        });
                    },
                });
            }
        );
    },
});

PVE.homelab.ensureGroup = function(configPanel) {
    var me = configPanel;
    if (me.savedItems[PVE.homelab.groupId] !== undefined) {
        return true;
    }
    try {
        me.insertNodes([{
            xtype: 'pveHomelabOverview',
            title: 'Hotte Lab Tools',
            iconCls: 'fa fa-flask',
            itemId: PVE.homelab.groupId,
            expandedOnInit: true,
            nodename: me.pveSelNode?.data?.node,
            pveSelNode: me.pveSelNode,
        }]);
        return true;
    } catch (e) {
        console.error('pve-homelab-tools: failed to add menu group', e);
        return false;
    }
};

/*
 * Add a tab to a PVE.node.Config instance.
 *
 * PVE.panel.Config (base class of PVE.node.Config) turns its items into the
 * left-hand menu tree inside initComponent and deletes me.items afterwards, so
 * pushing to me.items after callParent() throws. insertNodes() is the method
 * the panel itself uses to register menu entries; cards are created lazily
 * from me.savedItems when the entry is selected.
 */
PVE.homelab.addNodeTab = function(configPanel, item) {
    var me = configPanel;

    // Only show tabs the user can use. The API checks permissions anyway; this
    // just hides tabs that would only show "Permission check failed".
    // item.requiredCaps: [capability group, privilege], default ['nodes', 'Sys.Audit']
    var req = item.requiredCaps || ['nodes', 'Sys.Audit'];
    delete item.requiredCaps;
    if (!PVE.homelab.hasCap(req[0], req[1])) {
        return;
    }

    if (typeof me.insertNodes !== 'function' || !me.store) {
        console.warn('pve-homelab-tools: PVE.node.Config has no insertNodes(), tab skipped:', item.itemId);
        return;
    }
    if (me.savedItems && me.savedItems[item.itemId] !== undefined) {
        return; // already added
    }

    item.nodename = item.nodename || me.pveSelNode?.data?.node;
    item.pveSelNode = item.pveSelNode || me.pveSelNode;

    if (PVE.homelab.ensureGroup(me)) {
        item.groups = [PVE.homelab.groupId];
    }

    try {
        me.insertNodes([item]);
    } catch (e) {
        console.error('pve-homelab-tools: failed to add tab', item.itemId, e);
        return;
    }

    // The panel restores the last selected tab during initComponent, before our
    // tab existed. Re-apply the saved state if it points to this tab.
    if (me.hstateid && me.sp) {
        var state = me.sp.get(me.hstateid);
        if (state && (state.value === item.itemId || state.value === PVE.homelab.groupId)) {
            var menu = me.down('#menu');
            var node = me.store.getRoot().findChild('id', state.value, true);
            if (menu && node) {
                menu.setSelection(node);
            }
        }
    }
};

/*
 * Start a periodic store reload that is stopped when the view is destroyed
 * and skipped while the view is hidden (e.g. another tab is selected).
 */
PVE.homelab.startAutoRefresh = function(view, interval) {
    var task = Ext.TaskManager.start({
        run: function() {
            if (!view || view.destroyed) {
                return false; // stops the task
            }
            if (view.isVisible(true)) {
                view.getStore().load();
            }
            return true;
        },
        interval: interval,
        fireOnStart: false,
    });
    view.on('destroy', function() {
        Ext.TaskManager.stop(task);
    });
    return task;
};

PVE.homelab.getNode = function(view) {
    return view.pveSelNode?.data?.node || view.nodename || 'localhost';
};

/*
 * Capability check against the GuiCap state PVE stores at login
 * (same source PVE.node.Config uses for its own tabs).
 */
PVE.homelab.hasCap = function(group, priv) {
    if (Proxmox.UserName === 'root@pam') {
        return true;
    }
    var caps = Ext.state.Manager.get('GuiCap');
    if (!caps) {
        return true; // unknown: let the API decide
    }
    return !!(caps[group] && caps[group][priv]);
};

PVE.homelab.api = function(view, path) {
    return '/nodes/' + encodeURIComponent(PVE.homelab.getNode(view)) + '/homelab-tools/' + path;
};

// Task types of our worker tasks, shown in the task list / task viewer
if (Proxmox.Utils.override_task_descriptions) {
    Proxmox.Utils.override_task_descriptions({
        homelabnpm: ['CT', gettext('Create NPMplus LXC')],
        homelabhostbackup: ['', gettext('Host backup')],
        homelabhostrestore: ['', gettext('Host backup restore')],
        homelabupdate: ['', gettext('Update Hotte Lab Tools')],
    });
}

/*
 * Small HTML helpers shared by the panels (all text is HTML-encoded here).
 */
PVE.homelab.card = function(label, text, icon, color) {
    return '<div style="flex: 1; min-width: 170px; background: #f8f9fa; border-radius: 8px; padding: 12px;">' +
        '<div style="color: #666; font-size: 0.85em;">' + Ext.htmlEncode(label) + '</div>' +
        '<div style="font-size: 1.1em; font-weight: bold; color: ' + color + ';">' +
        '<i class="fa ' + icon + '"></i> ' + Ext.htmlEncode(text) + '</div></div>';
};

PVE.homelab.hint = function(text, level) {
    var colors = { info: ['#eaf4fd', '#3498db', 'fa-info-circle'], warn: ['#fff8e6', '#e67e22', 'fa-exclamation-triangle'], error: ['#ffeaea', '#e74c3c', 'fa-exclamation-circle'] };
    var c = colors[level || 'info'];
    return '<div style="margin-top: 10px; background: ' + c[0] + '; border-left: 4px solid ' + c[1] + '; padding: 8px 12px;">' +
        '<i class="fa ' + c[2] + '"></i> ' + Ext.htmlEncode(text) + '</div>';
};

PVE.homelab.resultHtml = function(ok, msg) {
    return '<span style="color: ' + (ok ? '#27ae60' : '#e74c3c') + ';">' +
        '<i class="fa fa-' + (ok ? 'check' : 'times') + '"></i> ' + Ext.htmlEncode(msg) + '</span>';
};

/*
 * Modal form window. onSubmit(values, win) gets the form values without empty
 * fields; formItems may contain any components (fieldsets, tabpanels ...).
 */
PVE.homelab.formWindow = function(title, width, items, submitText, onSubmit, extra) {
    var win = Ext.create('Ext.window.Window', Ext.apply({
        title: title,
        modal: true,
        width: width,
        layout: 'fit',
        items: [{
            xtype: 'form',
            bodyPadding: 15,
            scrollable: true,
            defaults: { anchor: '100%', labelWidth: 150 },
            items: items,
        }],
        buttons: [
            { text: gettext('Cancel'), handler: function() { win.close(); } },
            {
                text: submitText,
                formBind: true,
                handler: function() {
                    var form = win.down('form').getForm();
                    if (!form.isValid()) {
                        return;
                    }
                    var values = form.getValues();
                    Ext.Object.each(Ext.apply({}, values), function(k, v) {
                        if (v === '' || v === null || v === undefined) {
                            delete values[k];
                        }
                    });
                    onSubmit(values, win);
                },
            },
        ],
    }, extra || {}));
    win.show();
    return win;
};

// POST/DELETE helper with a masked window and an error dialog
PVE.homelab.request = function(opts) {
    var win = opts.win;
    if (win && opts.waitMsg !== false) {
        win.mask(opts.waitMsg || gettext('Please wait...'));
    }
    Proxmox.Utils.API2Request({
        url: opts.url,
        method: opts.method || 'POST',
        params: opts.params || {},
        timeout: opts.timeout || 60000,
        success: function(response) {
            if (win) {
                win.close();
            }
            if (opts.success) {
                opts.success(response.result.data, response);
            }
        },
        failure: function(response) {
            if (win && !win.destroyed) {
                win.unmask();
            }
            Ext.Msg.alert(gettext('Error'), response.htmlStatus);
            if (opts.failure) {
                opts.failure(response);
            }
        },
    });
};

PVE.homelab.showTask = function(upid, onDone) {
    Ext.create('Proxmox.window.TaskViewer', {
        autoShow: true,
        upid: upid,
        listeners: { destroy: function() { if (onDone) { onDone(); } } },
    });
};

PVE.homelab.formatTime = function(epoch) {
    if (!epoch) {
        return '-';
    }
    return Ext.Date.format(new Date(epoch * 1000), 'Y-m-d H:i');
};
