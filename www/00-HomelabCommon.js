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
