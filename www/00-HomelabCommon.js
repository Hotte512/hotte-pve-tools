/*
 * PVE HomeLab Tools - shared helpers
 *
 * Must be loaded before all other homelab-tools scripts (the installer
 * includes www/*.js in glob order, the "00-" prefix guarantees that).
 */
Ext.ns('PVE.homelab');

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
        if (state && state.value === item.itemId) {
            var menu = me.down('#menu');
            var node = me.store.getRoot().findChild('id', item.itemId, true);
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
