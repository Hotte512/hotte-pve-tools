/*
 * PVE HomeLab Tools - shared helpers
 *
 * Must be loaded before all other homelab-tools scripts (the installer
 * includes www/*.js in glob order, the "00-" prefix guarantees that).
 */
Ext.ns('PVE.homelab');

PVE.homelab.version = '0.12.0'; // keep in sync with install.sh PLUGIN_VERSION
PVE.homelab.groupId = 'homelab';
PVE.homelab.repoUrl = 'https://github.com/Hotte512/hotte-pve-tools';

// GitHub issue form with the versions filled in (template: bug_report.yml | test_feedback.yml).
// Opened in the user's browser only; nothing is sent before the user submits the form on GitHub.
PVE.homelab.issueUrl = function(template, installed) {
    var q = 'template=' + encodeURIComponent(template) +
        '&plugin-version=' + encodeURIComponent(installed || PVE.homelab.version);
    var pve = (PVE.VersionInfo || {}).version;
    if (pve) { q += '&pve-version=' + encodeURIComponent(pve); }
    return PVE.homelab.repoUrl + '/issues/new?' + q;
};

PVE.homelab.isTestVersion = function(v) {
    return /[~-](?:rc|beta|alpha)\d*$/.test(String(v || ''));
};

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
            ['fa-user-secret', gettext('Login Protection'), gettext('fail2ban for the Proxmox VE login and SSH: bans, failed logins')],
            ['fa-calendar-check-o', gettext('Backup Coverage'), gettext('Guests without backup job, never backed up or with old backups')],
            ['fa-certificate', gettext('Certificates'), gettext('Expiry of node and NPMplus certificates')],
            ['fa-download', gettext('Community Scripts'), gettext('Catalog of community-scripts.org: copy the install command, open the node shell')],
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
                        xtype: 'combobox',
                        itemId: 'channel',
                        fieldLabel: gettext('Channel'),
                        labelWidth: 60,
                        width: 210,
                        margin: '0 5 0 10',
                        editable: false,
                        queryMode: 'local',
                        store: [['stable', gettext('Stable')], ['beta', gettext('Beta (pre-releases)')]],
                        value: 'stable',
                        disabled: Proxmox.UserName !== 'root@pam',
                        listeners: { select: function(f, rec) { me.setChannel(rec.get('field1')); } },
                    },
                    {
                        xtype: 'button',
                        itemId: 'notesBtn',
                        text: gettext("What's new"),
                        iconCls: 'fa fa-file-text-o',
                        margin: '0 0 0 10',
                        disabled: true,
                        handler: function() { me.showNotes(); },
                    },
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
                xtype: 'container',
                layout: { type: 'hbox', align: 'middle' },
                margin: '-8 0 0 10',
                defaults: { disabled: Proxmox.UserName !== 'root@pam' },
                items: [
                    {
                        xtype: 'checkbox',
                        itemId: 'autoCheck',
                        boxLabel: Ext.htmlEncode(gettext('Check for updates daily in the background')) +
                            ' <i class="fa fa-info-circle" style="color: #888;" data-qtip="' +
                            Ext.htmlEncode(gettext('A systemd timer asks GitHub once a day for a new version, also when nobody opens this page. Off: the check runs only when this page is opened. Applies to all nodes of the cluster. Only root@pam can change it.')) +
                            '"></i>',
                        value: true,
                        listeners: {
                            change: function(f, value) {
                                if (!me.settingUsage) { me.setUpdateSetting('auto_check', value); }
                            },
                        },
                    },
                    {
                        xtype: 'checkbox',
                        itemId: 'usagePing',
                        margin: '0 0 0 20',
                        boxLabel: Ext.htmlEncode(gettext('Count this installation (anonymous)')) +
                            ' <i class="fa fa-info-circle" style="color: #888;" data-qtip="' +
                            Ext.htmlEncode(gettext('Once a day, the update check downloads a 1-byte file from the GitHub release. GitHub counts these downloads, so the author sees roughly how many installations exist. No ID, host name or configuration is sent. Applies to all nodes of the cluster. Only root@pam can change it.')) +
                            '"></i>',
                        value: true,
                        listeners: {
                            change: function(f, value) {
                                if (!me.settingUsage) { me.setUpdateSetting('usage_ping', value); }
                            },
                        },
                    },
                ],
            },
            {
                xtype: 'component',
                margin: '2 0 12 10',
                html: '<span style="color: #888;"><i class="fa fa-globe"></i> ' + Ext.htmlEncode(gettext(
                    'Update check, update and usage count connect to GitHub (github.com). Like with every download, GitHub sees the IP address of the host and the time. The author gets no IP addresses, only the number of downloads per release - and these numbers are public.')) +
                    '</span>',
            },
            {
                xtype: 'container',
                layout: { type: 'hbox', align: 'middle' },
                margin: '0 0 12 10',
                defaults: { xtype: 'button', margin: '0 8 0 0' },
                items: [
                    {
                        text: gettext('Report a problem'), iconCls: 'fa fa-bug',
                        handler: function() { window.open(PVE.homelab.issueUrl('bug_report.yml', me.installedVersion()), '_blank', 'noopener'); },
                    },
                    {
                        text: gettext('Give test feedback'), iconCls: 'fa fa-check-square-o',
                        tooltip: gettext('Tried a feature? Tell us whether it worked - "it just worked" helps too.'),
                        handler: function() { window.open(PVE.homelab.issueUrl('test_feedback.yml', me.installedVersion()), '_blank', 'noopener'); },
                    },
                    {
                        text: gettext('Test status'), iconCls: 'fa fa-list-ul',
                        tooltip: gettext('What was checked on the author\'s test host before a release and what not yet - no production experience yet'),
                        handler: function() { window.open(PVE.homelab.repoUrl + '/blob/main/TESTING-STATUS.md', '_blank', 'noopener'); },
                    },
                    {
                        text: gettext('User manual (German)'), iconCls: 'fa fa-book',
                        handler: function() { window.open(PVE.homelab.repoUrl + '/blob/main/docs/HANDBUCH.md', '_blank', 'noopener'); },
                    },
                    {
                        xtype: 'component', flex: 1,
                        html: '<span style="color: #888;">' + Ext.htmlEncode(gettext('Opens GitHub in a new tab. The issue form gets the plugin and Proxmox VE version; nothing is sent until you submit it.')) + '</span>',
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

    installedVersion: function() {
        return (this.updateData || {}).installed || PVE.homelab.version;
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
                Ext.String.format(gettext('Update {0} available'), Ext.htmlEncode(data.latest)) +
                (data.prerelease ? ' (' + gettext('pre-release') + ')' : '') + '</span>';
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

        if (data && data.channel === 'beta') {
            html += '<br><span style="color: #e67e22;">' + Ext.htmlEncode(gettext('Beta channel: pre-releases are offered as updates. They are meant for testing, not for production hosts.')) + '</span>';
        }

        if (PVE.homelab.isTestVersion(installed)) {
            html += '<br><span style="color: #e67e22;"><i class="fa fa-flask"></i> ' +
                Ext.htmlEncode(gettext('You run a test version: it was only checked on one test host. Please tell us what worked and what did not - "it just worked" helps too.')) +
                ' <a href="' + Ext.htmlEncode(PVE.homelab.issueUrl('test_feedback.yml', installed)) + '" target="_blank" rel="noopener noreferrer">' +
                gettext('Give test feedback') + '</a> &middot; <a href="' + Ext.htmlEncode(PVE.homelab.repoUrl + '/blob/main/TESTING-STATUS.md') +
                '" target="_blank" rel="noopener noreferrer">' + gettext('What still needs testing') + '</a></span>';
        }

        me.down('#updateStatus').setHtml(html);
        me.down('#updateBtn').setDisabled(!canUpdate);
        me.updateData = data;
        var notesBtn = me.down('#notesBtn');
        notesBtn.setDisabled(!(data && (data.notes || data.release_url)));
        notesBtn.setText(data && data.update_available ? gettext("What's new in") + ' ' + Ext.htmlEncode(data.latest) : gettext("What's new"));
        if (data && data.channel) {
            me.down('#channel').setValue(data.channel);
        }
        if (data && data.usage_ping !== undefined) {
            me.settingUsage = true;
            me.down('#usagePing').setValue(!!data.usage_ping);
            if (data.auto_check !== undefined) { me.down('#autoCheck').setValue(!!data.auto_check); }
            me.settingUsage = false;
        }
        me.latestVersion = data?.latest;
    },

    // Release notes of the latest release: "What's new" (WHATS-NEW.md, plain language) and
    // "Technical changes" (CHANGELOG.md), split at the heading written by packaging/release-notes.sh.
    showNotes: function() {
        var data = this.updateData || {};
        var notes = String(data.notes || '');
        var parts = notes.split(/^## Technical changes[ \t]*$/m);
        var head = parts[0].split(/^## Test status[ \t]*$/m);
        var user = head[0].replace(/^## What's new[ \t]*$/m, '');
        var testing = head.length > 1 ? head.slice(1).join('') : '';
        var tech = parts.length > 1 ? parts.slice(1).join('') : '';
        var footer = /^https:\/\/github\.com\//.test(data.release_url || '')
            ? '<a href="' + Ext.htmlEncode(data.release_url) + '" target="_blank" rel="noopener noreferrer">' +
                gettext('Open the release on GitHub') + '</a>'
            : '';
        var tab = function(title, text) {
            return {
                title: title,
                scrollable: true,
                bodyPadding: 12,
                html: text.trim()
                    ? PVE.homelab.miniMarkdown(text)
                    : '<p style="color: #888;">' + gettext('No release notes available.') + '</p>',
            };
        };
        var title = Ext.String.format(gettext('Hotte Lab Tools {0}'), data.latest || '') +
            (data.prerelease ? ' (' + gettext('pre-release') + ')' : '');
        var win = Ext.create('Ext.window.Window', {
            title: title,
            modal: true,
            width: 760,
            height: 560,
            layout: 'fit',
            items: [{
                xtype: 'tabpanel',
                items: tech
                    ? [tab(gettext("What's new"), user)]
                        .concat(testing.trim() ? [tab(gettext('Test status'), testing)] : [])
                        .concat([tab(gettext('Technical changes'), tech)])
                    : [tab(gettext("What's new"), notes)],
            }],
            bbar: footer ? [{ xtype: 'component', html: footer, padding: '0 8' }] : undefined,
            buttons: [{ text: gettext('Close'), handler: function() { win.close(); } }],
        });
        win.show();
    },

    // key: usage_ping or auto_check (cluster-wide settings, root@pam)
    setUpdateSetting: function(key, value) {
        var me = this;
        var params = {};
        params[key] = value ? 1 : 0;
        PVE.homelab.request({
            url: PVE.homelab.api(me, 'plugin-update-channel'),
            params: params,
            failure: function() {
                if (me.destroyed) { return; }
                me.loadUpdate(false);
            },
        });
    },

    setChannel: function(channel) {
        var me = this;
        var apply = function() {
            PVE.homelab.request({
                url: PVE.homelab.api(me, 'plugin-update-channel'),
                params: { channel: channel },
                success: function() {
                    if (me.destroyed) { return; }
                    me.loadUpdate(true);
                },
                failure: function() {
                    if (me.destroyed) { return; }
                    me.loadUpdate(false);
                },
            });
        };
        if (channel !== 'beta') {
            apply();
            return;
        }
        Ext.Msg.confirm(gettext('Update channel'),
            gettext('Switch to the beta channel? Pre-releases (e.g. 1.2.0-rc1) are then offered as updates on all nodes. They are meant for testing on a test host, not for production. Switching back to stable does not downgrade an installed pre-release; the next final release replaces it.'),
            function(btn) {
                if (btn === 'yes') {
                    apply();
                } else {
                    me.down('#channel').setValue('stable');
                }
            });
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
                                gettext('If the task finished successfully, wait about 10 seconds (pvedaemon and pveproxy restart), then reload the browser (Ctrl+Shift+R) to load the new GUI.'));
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
        homelabfail2ban: ['', gettext('Install fail2ban')],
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

// Minimal markdown -> HTML for release notes. Everything is HTML-escaped first; only headings, lists,
// rules, **bold**, *italic*, `code` and https links are turned into markup.
PVE.homelab.miniMarkdown = function(text) {
    var inline = function(s) {
        return Ext.htmlEncode(s)
            .replace(/`([^`]+)`/g, '<code>$1</code>')
            .replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>')
            .replace(/(^|[\s(])\*([^*\s][^*]*)\*/g, '$1<i>$2</i>')
            .replace(/\[([^\]]+)\]\((https:\/\/[^\s)"]+)\)/g, '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>');
    };
    var out = [];
    var list = false;
    var para = [];
    var flushPara = function() {
        if (para.length) {
            out.push('<p style="margin: 0 0 8px 0;">' + para.map(inline).join(' ') + '</p>');
            para = [];
        }
    };
    var closeList = function() {
        if (list) {
            out.push('</li></ul>');
            list = false;
        }
    };
    String(text || '').replace(/\r/g, '').split('\n').forEach(function(line) {
        var m;
        if ((m = /^(#{1,4})\s+(.*)$/.exec(line))) {
            flushPara();
            closeList();
            var lvl = Math.min(m[1].length + 2, 5);
            out.push('<h' + lvl + ' style="margin: 12px 0 6px 0;">' + inline(m[2]) + '</h' + lvl + '>');
        } else if (/^-{3,}\s*$/.test(line)) {
            flushPara();
            closeList();
            out.push('<hr>');
        } else if ((m = /^\s{0,2}[-*]\s+(.*)$/.exec(line))) {
            flushPara();
            out.push(list ? '</li><li>' : '<ul style="margin: 0 0 8px 0; padding-left: 20px;"><li>');
            list = true;
            out.push(inline(m[1]));
        } else if (list && /^\s{2,}\S/.test(line)) {
            out.push(' ' + inline(line.trim()));
        } else if (!line.trim()) {
            flushPara();
            closeList();
        } else {
            closeList();
            para.push(line.trim());
        }
    });
    flushPara();
    closeList();
    return '<div style="line-height: 1.5;">' + out.join('') + '</div>';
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

/*
 * Address list field ("only from" / "without password from") with buttons for the stored
 * "my addresses" (GET/POST my-addresses, cluster-wide) and the address the browser connects from.
 * cfg: name, fieldLabel, emptyText, value, height, ipv4Only (port forwards: IPv4 only).
 */
PVE.homelab.addressField = function(cfg) {
    var split = function(t) {
        return (t || '').split(/[\s,;]+/).filter(function(x) { return x !== ''; });
    };
    var usable = function(a) { return !cfg.ipv4Only || a.indexOf(':') < 0; };
    var api = '/nodes/' + encodeURIComponent(Proxmox.NodeName) + '/homelab-tools/my-addresses';
    var state = { stored: [], client: '' };

    var add = function(box, list) {
        var f = box.down('textarea');
        var cur = split(f.getValue());
        list.filter(usable).forEach(function(a) {
            if (cur.indexOf(a) < 0) cur.push(a);
        });
        f.setValue(cur.join('\n'));
    };
    var showInfo = function(box) {
        var stored = state.stored.filter(usable);
        var parts = [];
        parts.push(stored.length
            ? Ext.String.format(gettext('My addresses: {0}'), Ext.htmlEncode(stored.join(', ')))
            : gettext('No addresses saved yet.'));
        if (state.client) {
            parts.push(Ext.String.format(gettext('This browser connects from {0} (behind a VPN or NAT router this can differ from your public IP).'),
                Ext.htmlEncode(state.client)));
        }
        box.down('#addrInfo').setHtml(parts.join('<br>'));
        box.down('#insertMine').setDisabled(!stored.length);
        box.down('#insertClient').setDisabled(!state.client || !usable(state.client));
    };

    return {
        xtype: 'container', layout: 'anchor', defaults: { anchor: '100%', labelWidth: 150 },
        items: [
            {
                xtype: 'textarea', name: cfg.name, fieldLabel: cfg.fieldLabel, height: cfg.height || 70,
                emptyText: cfg.emptyText || '', value: cfg.value || '',
            },
            {
                xtype: 'container', layout: { type: 'hbox' }, margin: '0 0 4 155',
                defaults: { xtype: 'button', margin: '0 5 0 0' },
                items: [
                    {
                        text: gettext('Insert my addresses'), itemId: 'insertMine', iconCls: 'fa fa-user', disabled: true,
                        handler: function(b) { add(b.up('container').up('container'), state.stored); },
                    },
                    {
                        text: gettext('Insert current IP'), itemId: 'insertClient', iconCls: 'fa fa-desktop', disabled: true,
                        handler: function(b) { add(b.up('container').up('container'), [state.client]); },
                    },
                    {
                        text: gettext('Save as my addresses'), iconCls: 'fa fa-floppy-o',
                        tooltip: gettext('Store the addresses of this field for all dialogs (cluster-wide).'),
                        handler: function(b) {
                            var box = b.up('container').up('container');
                            var list = split(box.down('textarea').getValue());
                            // IPv4-only fields do not drop stored IPv6 addresses
                            if (cfg.ipv4Only) {
                                list = list.concat(state.stored.filter(function(a) { return !usable(a); }));
                            }
                            Proxmox.Utils.API2Request({
                                url: api,
                                method: 'POST',
                                params: { addresses: list.join(' ') },
                                failure: function(r) { Ext.Msg.alert(gettext('Error'), r.htmlStatus); },
                                success: function(r) {
                                    state.stored = r.result.data.addresses || [];
                                    if (!box.destroyed) showInfo(box);
                                    Ext.toast(Ext.htmlEncode(r.result.data.message));
                                },
                            });
                        },
                    },
                ],
            },
            { xtype: 'component', itemId: 'addrInfo', margin: '0 0 10 155', style: 'color: #666; font-size: 0.9em;', html: '' },
        ],
        listeners: {
            afterrender: function(box) {
                Proxmox.Utils.API2Request({
                    url: api,
                    method: 'GET',
                    success: function(r) {
                        var d = r.result.data || {};
                        state.stored = d.addresses || [];
                        state.client = d.client_ip || '';
                        if (!box.destroyed) showInfo(box);
                    },
                });
            },
        },
    };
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

/*
 * Safe apply (automatic rollback, see "MODULE: Safe Apply" in HomelabTools.pm)
 *
 * PVE.homelab.previewWindow(opts): shows the changes before they are applied.
 *   opts: title, intro, lines (array) or text, warning, warnLevel, forceLabel (checkbox that
 *   must be ticked), confirmWord (must be typed), applyText, onApply(win, force), onCancel()
 * PVE.homelab.safeConfirm(rb, opts): countdown dialog "Keep these changes?".
 *   rb: { id, node, remaining|timeout, timer_active } from the API,
 *   opts: title, text, onDone(result) with result 'kept' | 'reverted' | 'unknown'.
 *   Without a click the host reverts by itself (systemd timer), also if the browser
 *   lost the connection.
 * PVE.homelab.safeCheckPending(node, onDone): reopens the dialog for changes that still
 *   wait for confirmation (e.g. after a page reload).
 */
PVE.homelab.previewWindow = function(opts) {
    var items = [];
    if (opts.intro) {
        items.push({ xtype: 'component', html: '<p style="margin-top: 0;">' + Ext.htmlEncode(opts.intro) + '</p>' });
    }
    var text = opts.lines ? opts.lines.join('\n') : (opts.text || '');
    items.push({
        xtype: 'component',
        html: '<pre style="font-family: monospace; font-size: 12px; background: #f5f5f5; border: 1px solid #ddd; ' +
            'padding: 8px; max-height: 300px; overflow: auto; white-space: pre-wrap; margin: 0;">' +
            Ext.htmlEncode(text || gettext('(no changes)')) + '</pre>',
    });
    if (opts.warning) {
        items.push({ xtype: 'component', html: PVE.homelab.hint(opts.warning, opts.warnLevel || 'warn') });
    }
    var check = function() {
        var ok = true;
        var force = win.down('#force');
        var word = win.down('#confirmWord');
        if (force && !force.getValue()) {
            ok = false;
        }
        if (word && word.getValue() !== opts.confirmWord) {
            ok = false;
        }
        win.down('#applyBtn').setDisabled(!ok);
    };
    if (opts.forceLabel) {
        items.push({
            xtype: 'checkbox', itemId: 'force', boxLabel: opts.forceLabel, margin: '10 0 0 0',
            listeners: { change: function() { check(); } },
        });
    }
    if (opts.confirmWord) {
        items.push({
            xtype: 'textfield', itemId: 'confirmWord', margin: '10 0 0 0', labelWidth: 250, width: '100%',
            fieldLabel: Ext.String.format(gettext('Type {0} to confirm'), opts.confirmWord),
            listeners: { change: function() { check(); } },
        });
    }
    var cancelled = false;
    var win = Ext.create('Ext.window.Window', {
        title: opts.title,
        modal: true,
        closable: false,
        width: opts.width || 700,
        bodyPadding: 15,
        scrollable: true,
        items: items,
        buttons: [
            {
                text: gettext('Cancel'),
                handler: function() {
                    cancelled = true;
                    win.close();
                    if (opts.onCancel) {
                        opts.onCancel();
                    }
                },
            },
            {
                text: opts.applyText || gettext('Apply'),
                itemId: 'applyBtn',
                iconCls: 'fa fa-check',
                handler: function() {
                    var force = win.down('#force');
                    opts.onApply(win, force ? !!force.getValue() : false);
                },
            },
        ],
    });
    win.show();
    check();
    return win;
};

PVE.homelab.safeDialogs = {};

PVE.homelab.safeConfirm = function(rb, opts) {
    opts = opts || {};
    if (!rb || !rb.id || !rb.node) {
        return null;
    }
    if (PVE.homelab.safeDialogs[rb.id]) {
        return PVE.homelab.safeDialogs[rb.id];
    }
    var base = '/nodes/' + encodeURIComponent(rb.node) + '/homelab-tools/';
    var noTimer = rb.timer_active === 0;
    var seconds = rb.remaining !== undefined ? rb.remaining : (rb.timeout || 60);
    var deadline = Date.now() + seconds * 1000;
    var finished = false;
    var task = null;
    var win;

    var setInfo = function(html) {
        if (win && !win.destroyed) {
            win.down('#countdown').setHtml(html);
        }
    };
    var stopTask = function() {
        if (task) {
            Ext.TaskManager.stop(task);
            task = null;
        }
    };
    var finish = function(result) {
        if (finished) {
            return;
        }
        finished = true;
        stopTask();
        delete PVE.homelab.safeDialogs[rb.id];
        if (win && !win.destroyed) {
            win.close();
        }
        if (opts.onDone) {
            opts.onDone(result);
        }
    };
    var showClose = function() {
        win.down('#keepBtn').setDisabled(true);
        win.down('#revertBtn').setDisabled(true);
        win.down('#closeBtn').setHidden(false);
    };
    // countdown over: the host reverts by itself, find out whether that worked
    var watch = function(tries) {
        Proxmox.Utils.API2Request({
            url: base + 'safe-pending',
            method: 'GET',
            timeout: 10000,
            success: function(r) {
                var e = (r.result.data || []).find(function(x) { return x.id === rb.id; });
                if (!e || e.state === 'reverted') {
                    setInfo(PVE.homelab.hint(e
                        ? gettext('The changes were reverted automatically.')
                        : gettext('The change is no longer pending.'), 'info'));
                    showClose();
                    win.result = e ? 'reverted' : 'unknown';
                } else if (tries > 0) {
                    Ext.defer(function() { watch(tries - 1); }, 3000);
                } else {
                    setInfo(PVE.homelab.hint(gettext('The rollback has not finished yet. Check the state later (reload this tab).'), 'warn'));
                    showClose();
                }
            },
            failure: function() {
                if (tries > 0) {
                    Ext.defer(function() { watch(tries - 1); }, 3000);
                    return;
                }
                setInfo(PVE.homelab.hint(gettext('No connection to the host. It reverts the changes by itself - reload the page in a minute.'), 'warn'));
                showClose();
            },
        });
    };
    var tick = function() {
        var left = Math.max(0, Math.round((deadline - Date.now()) / 1000));
        if (left > 0) {
            setInfo('<div style="font-size: 1.3em; margin: 10px 0;"><i class="fa fa-clock-o"></i> ' +
                Ext.String.format(gettext('Automatic rollback in {0} s'), '<b>' + left + '</b>') + '</div>');
            return true;
        }
        stopTask();
        win.down('#keepBtn').setDisabled(true);
        setInfo(PVE.homelab.hint(gettext('Time is up: the host reverts the changes now ...'), 'warn'));
        Ext.defer(function() { watch(10); }, 4000);
        return false;
    };
    var keep = function() {
        win.mask(gettext('Please wait...'));
        Proxmox.Utils.API2Request({
            url: base + 'safe-confirm',
            method: 'POST',
            params: { id: rb.id },
            timeout: 15000,
            success: function() {
                finish('kept');
            },
            failure: function(r) {
                win.unmask();
                setInfo(PVE.homelab.hint(gettext('Could not confirm the change') + ': ' + (r.result?.message || r.statusText || ''), 'error'));
            },
        });
    };
    var revert = function() {
        Ext.Msg.confirm(gettext('Revert now'), gettext('Restore the previous configuration now?'), function(btn) {
            if (btn !== 'yes') {
                return;
            }
            stopTask();
            win.mask(gettext('Reverting ...'));
            Proxmox.Utils.API2Request({
                url: base + 'safe-revert',
                method: 'POST',
                params: { id: rb.id },
                timeout: 200000,
                success: function() {
                    finish('reverted');
                },
                failure: function(r) {
                    win.unmask();
                    setInfo(PVE.homelab.hint(gettext('Revert failed or the connection was lost') + ': ' + (r.result?.message || r.statusText || ''), 'error'));
                    showClose();
                },
            });
        });
    };

    win = Ext.create('Ext.window.Window', {
        title: opts.title || gettext('Keep these changes?'),
        modal: true,
        closable: false,
        width: 520,
        bodyPadding: 15,
        items: [
            {
                xtype: 'component',
                html: '<p style="margin-top: 0;">' + Ext.htmlEncode(opts.text || rb.description ||
                    gettext('The change has been applied.')) + '</p><p>' +
                    Ext.htmlEncode(noTimer
                        ? gettext('The rollback timer is not running (was the host rebooted?). Keep the change or revert it.')
                        : gettext('If this page still works, click "Keep changes". Without confirmation the host restores the previous configuration automatically - also if you lost the connection.')) + '</p>',
            },
            { xtype: 'component', itemId: 'countdown', html: '' },
        ],
        buttons: [
            { text: gettext('Revert now'), itemId: 'revertBtn', iconCls: 'fa fa-undo', handler: revert },
            { text: gettext('Close'), itemId: 'closeBtn', hidden: true, handler: function() { finish(win.result || 'unknown'); } },
            { text: gettext('Keep changes'), itemId: 'keepBtn', iconCls: 'fa fa-check', handler: keep },
        ],
    });
    PVE.homelab.safeDialogs[rb.id] = win;
    win.show();
    if (!noTimer) {
        task = Ext.TaskManager.start({ run: tick, interval: 1000 });
    }
    return win;
};

PVE.homelab.safeCheckPending = function(node, onDone) {
    if (!node) {
        return;
    }
    Proxmox.Utils.API2Request({
        url: '/nodes/' + encodeURIComponent(node) + '/homelab-tools/safe-pending',
        method: 'GET',
        success: function(r) {
            (r.result.data || []).forEach(function(p) {
                if (p.state === 'pending' && !PVE.homelab.safeDialogs[p.id]) {
                    p.node = p.node || node;
                    PVE.homelab.safeConfirm(p, {
                        text: Ext.String.format(gettext('A change waits for confirmation: {0}'), p.description || p.kind),
                        onDone: onDone,
                    });
                }
            });
        },
        failure: function() { /* older backend or no permission: nothing to show */ },
    });
};
