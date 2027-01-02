/*
 * PVE HomeLab Tools - shared helpers
 *
 * Must be loaded before all other homelab-tools scripts (the installer
 * includes www/*.js in glob order, the "00-" prefix guarantees that).
 */
Ext.ns('PVE.homelab');

PVE.homelab.version = '0.14.0'; // keep in sync with install.sh PLUGIN_VERSION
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
 * inserted below it (insertNodes() "groups"). Selecting it shows a short overview:
 * version + update state in one line, the tools as tiles, help links at the bottom.
 */
PVE.homelab.overviewTools = [
    // [tab itemId, icon, name, short description]
    ['homelab-storage', 'fa-hdd-o', gettext('Network Storage'), gettext('Guests, status, reconnect')],
    ['homelab-backup', 'fa-archive', gettext('Backup Tasks'), gettext('Stop hanging backups')],
    ['homelab-backup-coverage', 'fa-calendar-check-o', gettext('Backup Coverage'), gettext('Guests without a backup')],
    ['homelab-hostbackup', 'fa-floppy-o', gettext('Host Backup'), gettext('Host files to a PBS')],
    ['homelab-nat', 'fa-random', gettext('Port Forwarding'), gettext('NAT, 1:1 NAT, routing')],
    ['homelab-proxy', 'fa-exchange', gettext('Reverse Proxy'), gettext('NPMplus, proxy hosts')],
    ['homelab-firewall', 'fa-shield', gettext('Simple Firewall'), gettext('Presets and lockdown')],
    ['homelab-dns', 'fa-globe', gettext('DNS Aliases'), gettext('Dyndns in firewall rules')],
    ['homelab-login', 'fa-user-secret', gettext('Login Protection'), gettext('fail2ban for login and SSH')],
    ['homelab-netwizard', 'fa-sitemap', gettext('Network Wizard'), gettext('Private network, NAT')],
    ['homelab-ips', 'fa-list', gettext('IP Overview'), gettext('Addresses of all guests')],
    ['homelab-certs', 'fa-certificate', gettext('Certificates'), gettext('Expiry at a glance')],
    ['homelab-disks', 'fa-heartbeat', gettext('Disk Health'), gettext('SMART and ZFS status')],
    ['homelab-singlenode', 'fa-cube', gettext('Single Node'), gettext('Quorum, HA services')],
    ['homelab-cron', 'fa-clock-o', gettext('Scheduled Tasks'), gettext('Cron jobs and timers')],
    ['homelab-community-scripts', 'fa-download', gettext('Community Scripts'), gettext('Catalog, copy command')],
];

PVE.homelab.pill = function(html, color, qtip) {
    return '<span style="display: inline-block; padding: 1px 8px; margin-right: 6px; border-radius: 10px; font-size: 12px;' +
        ' background: ' + color + '22; color: ' + color + '; border: 1px solid ' + color + '55;"' +
        (qtip ? ' data-qtip="' + Ext.htmlEncode(qtip) + '"' : '') + '>' + html + '</span>';
};

Ext.define('PVE.homelab.Overview', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabOverview',
    scrollable: true,
    bodyPadding: 15,

    initComponent: function() {
        var me = this;
        var notRoot = Proxmox.UserName !== 'root@pam';
        var rootHint = notRoot ? ' ' + gettext('Only root@pam can change it.') : '';

        me.items = [
            {
                xtype: 'container',
                layout: { type: 'hbox', align: 'middle' },
                items: [
                    {
                        xtype: 'component',
                        html: '<span style="font-size: 18px; font-weight: bold; margin-right: 10px;">Hotte Lab Tools</span>',
                    },
                    { xtype: 'component', itemId: 'updateStatus', flex: 1, html: '' },
                    {
                        xtype: 'button',
                        itemId: 'updateBtn',
                        text: gettext('Update'),
                        iconCls: 'fa fa-download',
                        hidden: true,
                        margin: '0 6 0 0',
                        handler: function() { me.runUpdate(); },
                    },
                    {
                        xtype: 'button',
                        itemId: 'notesBtn',
                        text: gettext("What's new"),
                        iconCls: 'fa fa-file-text-o',
                        margin: '0 6 0 0',
                        disabled: true,
                        handler: function() { me.showNotes(); },
                    },
                    {
                        xtype: 'button',
                        itemId: 'checkBtn',
                        text: gettext('Check now'),
                        iconCls: 'fa fa-refresh',
                        margin: '0 6 0 0',
                        handler: function() { me.loadUpdate(true); },
                    },
                    {
                        xtype: 'button',
                        itemId: 'settingsBtn',
                        iconCls: 'fa fa-cog',
                        tooltip: gettext('Update settings'),
                        menu: {
                            width: 380,
                            items: [
                                {
                                    itemId: 'channelStable', text: gettext('Channel: stable'),
                                    xtype: 'menucheckitem', group: 'hl-channel', checked: true, disabled: notRoot,
                                    tooltip: gettext('Only final releases are offered as updates.') + rootHint,
                                    checkHandler: function(item, checked) { if (checked && !me.settingUsage) { me.setChannel('stable'); } },
                                },
                                {
                                    itemId: 'channelBeta', text: gettext('Channel: beta (pre-releases)'),
                                    xtype: 'menucheckitem', group: 'hl-channel', disabled: notRoot,
                                    tooltip: gettext('Pre-releases (e.g. 1.2.0-rc1) are offered as updates. They are meant for testing, not for production hosts.') + rootHint,
                                    checkHandler: function(item, checked) { if (checked && !me.settingUsage) { me.setChannel('beta'); } },
                                },
                                '-',
                                {
                                    itemId: 'autoCheck', text: gettext('Check for updates daily in the background'),
                                    xtype: 'menucheckitem', checked: true, disabled: notRoot,
                                    tooltip: gettext('A systemd timer asks GitHub once a day for a new version, also when nobody opens this page. Off: the check runs only when this page is opened. Applies to all nodes of the cluster.') + rootHint,
                                    checkHandler: function(item, checked) { if (!me.settingUsage) { me.setUpdateSetting('auto_check', checked); } },
                                },
                                {
                                    itemId: 'usagePing', text: gettext('Count this installation (anonymous)'),
                                    xtype: 'menucheckitem', checked: true, disabled: notRoot,
                                    tooltip: gettext('Once a day, the update check downloads a 1-byte file from the GitHub release. GitHub counts these downloads, so the author sees roughly how many installations exist. No ID, host name or configuration is sent. Applies to all nodes of the cluster.') + rootHint,
                                    checkHandler: function(item, checked) { if (!me.settingUsage) { me.setUpdateSetting('usage_ping', checked); } },
                                },
                                '-',
                                {
                                    xtype: 'component',
                                    padding: '4 8',
                                    style: 'white-space: normal; color: #888; font-size: 12px;',
                                    html: '<i class="fa fa-globe"></i> ' + Ext.htmlEncode(gettext(
                                        'Update check, update and usage count connect to GitHub (github.com). Like with every download, GitHub sees the IP address of the host and the time. The author gets no IP addresses, only the number of downloads per release - and these numbers are public.')),
                                },
                            ],
                        },
                    },
                ],
            },
            { xtype: 'component', itemId: 'updateExtra', hidden: true, margin: '6 0 0 0', html: '' },
            { xtype: 'component', itemId: 'testBanner', hidden: true, margin: '10 0 0 0', html: '' },
            {
                xtype: 'component',
                itemId: 'tiles',
                margin: '14 0 0 0',
                html: '',
                listeners: {
                    click: {
                        element: 'el',
                        delegate: '[data-hl-tab]',
                        fn: function(e, target) { me.openTab(target.getAttribute('data-hl-tab')); },
                    },
                },
            },
            {
                xtype: 'component',
                itemId: 'footer',
                margin: '16 0 0 0',
                html: me.footerHtml(),
                listeners: {
                    click: {
                        element: 'el',
                        delegate: '[data-hl-action]',
                        fn: function(e, target) {
                            e.preventDefault();
                            me.footerAction(target.getAttribute('data-hl-action'));
                        },
                    },
                },
            },
        ];
        me.items.push({
            xtype: 'component',
            itemId: 'privacy',
            margin: '6 0 0 0',
            html: me.privacyHtml(null),
            listeners: {
                click: {
                    element: 'el',
                    delegate: '[data-hl-action]',
                    fn: function(e) {
                        e.preventDefault();
                        me.down('#settingsBtn').showMenu();
                    },
                },
            },
        });
        me.callParent();
        me.on('afterrender', function() {
            me.renderTiles();
            me.loadUpdate(false);
        });
    },

    configPanel: function() {
        return this.findParentBy(function(c) { return typeof c.selectById === 'function'; });
    },

    // Tiles only for the tabs that exist for this user (addNodeTab skips tabs without permission)
    renderTiles: function() {
        var me = this;
        var cfg = me.configPanel();
        var saved = cfg && cfg.savedItems;
        var tiles = PVE.homelab.overviewTools.filter(function(t) {
            return !saved || saved[t[0]] !== undefined;
        }).map(function(t) {
            return '<div class="hl-tile" data-hl-tab="' + Ext.htmlEncode(t[0]) + '" role="button" tabindex="0">' +
                '<i class="fa fa-fw ' + t[1] + '"></i><div><b>' + Ext.htmlEncode(t[2]) + '</b>' +
                '<span>' + Ext.htmlEncode(t[3]) + '</span></div></div>';
        });
        me.down('#tiles').setHtml(
            '<style>' +
            '.hl-tiles { display: grid; grid-template-columns: repeat(auto-fill, minmax(200px, 1fr)); gap: 8px; }' +
            '.hl-tile { display: flex; gap: 10px; align-items: flex-start; padding: 10px 12px; cursor: pointer;' +
            ' border: 1px solid rgba(128,128,128,0.35); border-radius: 6px; }' +
            '.hl-tile:hover, .hl-tile:focus { background: rgba(128,128,128,0.12); outline: none; }' +
            '.hl-tile i { font-size: 18px; margin-top: 2px; opacity: 0.75; }' +
            '.hl-tile b { display: block; }' +
            '.hl-tile span { font-size: 12px; opacity: 0.7; }' +
            '</style><div class="hl-tiles">' + tiles.join('') + '</div>');
        // keyboard: Enter/Space on a focused tile opens it
        me.down('#tiles').getEl().on('keydown', function(e, target) {
            if (e.getKey() === e.ENTER || e.getKey() === e.SPACE) {
                e.preventDefault();
                me.openTab(target.getAttribute('data-hl-tab'));
            }
        }, null, { delegate: '[data-hl-tab]' });
    },

    openTab: function(itemId) {
        var cfg = this.configPanel();
        if (cfg && itemId) {
            cfg.selectById(itemId);
        }
    },

    footerHtml: function() {
        var link = function(action, icon, text) {
            return '<a href="#" data-hl-action="' + action + '" style="margin-right: 18px; white-space: nowrap;">' +
                '<i class="fa fa-fw ' + icon + '"></i> ' + Ext.htmlEncode(text) + '</a>';
        };
        return '<div style="border-top: 1px solid rgba(128,128,128,0.35); padding-top: 10px; display: flex; flex-wrap: wrap; align-items: center;">' +
            link('manual', 'fa-book', gettext('User manual')) +
            link('test-status', 'fa-list-ul', gettext('Test status')) +
            link('report', 'fa-bug', gettext('Report a problem')) +
            link('feedback', 'fa-check-square-o', gettext('Give test feedback')) +
            link('discussions', 'fa-comments-o', gettext('Questions and ideas')) +
            '<span style="flex: 1;"></span><span style="color: #888; font-size: 12px;">' +
            Ext.htmlEncode(gettext('Independent project, not affiliated with Proxmox Server Solutions GmbH.')) + '</span></div>' +
            '<div style="color: #888; font-size: 12px; margin-top: 4px;">' +
            Ext.htmlEncode(gettext('Report a problem, test feedback and questions open GitHub in a new tab. The issue form gets the plugin and Proxmox VE version; nothing is sent until you submit it.')) +
            '</div>';
    },

    // Short, always visible note what the plugin sends to GitHub, with the current settings
    privacyHtml: function(data) {
        var check = data && data.auto_check !== undefined
            ? (data.auto_check ? gettext('daily in the background') : gettext('only when this page is opened'))
            : '';
        var count = data && data.usage_ping !== undefined ? (data.usage_ping ? gettext('on') : gettext('off')) : '';
        var state = check
            ? Ext.String.format(gettext('Update check: {0}. Anonymous installation count: {1}.'), check, count) + ' '
            : '';
        return '<div style="color: #888; font-size: 12px;"><i class="fa fa-globe"></i> ' +
            Ext.htmlEncode(gettext('Connections to GitHub:') + ' ' + state +
                gettext('GitHub sees the IP address of the host; the author only sees public download numbers, no IP addresses.')) +
            ' <a href="#" data-hl-action="settings">' + Ext.htmlEncode(gettext('Change in the settings')) + '</a>' +
            ' (<i class="fa fa-cog"></i> ' + Ext.htmlEncode(gettext('top right')) + ').</div>';
    },

    footerAction: function(action) {
        var me = this;
        var open = function(url) { window.open(url, '_blank', 'noopener'); };
        switch (action) {
            case 'manual': PVE.homelab.showDoc(me, PVE.homelab.manualDoc()); break;
            case 'test-status': PVE.homelab.showDoc(me, 'test-status'); break;
            case 'report': open(PVE.homelab.issueUrl('bug_report.yml', me.installedVersion())); break;
            case 'feedback': open(PVE.homelab.issueUrl('test_feedback.yml', me.installedVersion())); break;
            case 'discussions': open(PVE.homelab.repoUrl + '/discussions'); break;
            default: break;
        }
    },

    installedVersion: function() {
        return (this.updateData || {}).installed || PVE.homelab.version;
    },

    // Show the update state (data = result of GET plugin-update, or null if the call failed)
    showUpdate: function(data) {
        var me = this;
        var node = PVE.homelab.getNode(me);
        var installed = data?.installed || PVE.homelab.version;
        var canUpdate = false;
        var extra = '';
        var checked = data && data.checked_at
            ? gettext('checked') + ' ' + PVE.homelab.formatTime(data.checked_at) : '';
        var clusterNote = Ext.String.format(
            gettext('An update applies only to node {0}. In a cluster, update every node separately.'), node);
        var state;

        if (!data || data.error || !data.latest) {
            state = PVE.homelab.pill('<i class="fa fa-question-circle"></i> ' + gettext('Check not possible'), '#888888',
                gettext('The repository on GitHub could not be reached.') + (data && data.error ? ' ' + data.error : ''));
        } else if (data.update_available) {
            canUpdate = data.install_method === 'deb' && Proxmox.UserName === 'root@pam';
            state = PVE.homelab.pill('<i class="fa fa-arrow-circle-up"></i> ' +
                Ext.htmlEncode(Ext.String.format(gettext('Update {0} available'), data.latest)) +
                (data.prerelease ? ' (' + gettext('pre-release') + ')' : ''), '#e67e22',
                clusterNote + (checked ? ' (' + checked + ')' : ''));
            if (data.install_method !== 'deb') {
                extra = gettext('Installed with install.sh: automatic update is only available for the .deb package. Download the new version and run install.sh again.');
            } else if (Proxmox.UserName !== 'root@pam') {
                extra = gettext('Only root@pam can install the update.');
            }
        } else {
            state = PVE.homelab.pill('<i class="fa fa-check-circle"></i> ' + gettext('Up to date'), '#27ae60',
                clusterNote + (checked ? ' (' + checked + ')' : ''));
        }

        var html = PVE.homelab.pill(Ext.htmlEncode(installed), '#888888', gettext('Installed version')) + state;
        if (data && data.channel === 'beta') {
            html += PVE.homelab.pill(gettext('Beta channel'), '#e67e22',
                gettext('Pre-releases are offered as updates. They are meant for testing, not for production hosts.'));
        }
        me.down('#updateStatus').setHtml(html);

        var extraCmp = me.down('#updateExtra');
        extraCmp.setHtml(extra ? '<span style="color: #888;">' + Ext.htmlEncode(extra) + '</span>' : '');
        extraCmp.setHidden(!extra);

        var banner = me.down('#testBanner');
        if (PVE.homelab.isTestVersion(installed)) {
            banner.setHtml('<div style="background: rgba(230,126,34,0.12); border: 1px solid rgba(230,126,34,0.45);' +
                ' border-radius: 6px; padding: 7px 12px; display: flex; flex-wrap: wrap; gap: 6px 14px; align-items: center;">' +
                '<span style="flex: 1; min-width: 260px;"><i class="fa fa-flask" style="color: #e67e22;"></i> ' +
                Ext.htmlEncode(gettext('Test version: only checked on one test host so far. Please tell us how it works for you - a short "it worked" helps too.')) + '</span>' +
                '<a href="#" data-hl-action="test-status">' + gettext('Test status') + '</a>' +
                '<a href="#" data-hl-action="feedback">' + gettext('Give test feedback') + '</a></div>');
            if (!me.bannerListener) {
                me.bannerListener = true;
                banner.getEl().on('click', function(e, target) {
                    e.preventDefault();
                    me.footerAction(target.getAttribute('data-hl-action'));
                }, null, { delegate: '[data-hl-action]' });
            }
        }
        banner.setHidden(!PVE.homelab.isTestVersion(installed));

        var updateBtn = me.down('#updateBtn');
        updateBtn.setHidden(!(data && data.update_available));
        updateBtn.setDisabled(!canUpdate);
        me.updateData = data;
        var notesBtn = me.down('#notesBtn');
        notesBtn.setDisabled(!(data && (data.notes || data.release_url)));
        notesBtn.setText(data && data.update_available ? gettext("What's new in") + ' ' + Ext.htmlEncode(data.latest) : gettext("What's new"));

        var menu = me.down('#settingsBtn').getMenu();
        me.settingUsage = true;
        if (data && data.channel) {
            menu.down(data.channel === 'beta' ? '#channelBeta' : '#channelStable').setChecked(true);
        }
        if (data && data.usage_ping !== undefined) {
            menu.down('#usagePing').setChecked(!!data.usage_ping);
        }
        if (data && data.auto_check !== undefined) {
            menu.down('#autoCheck').setChecked(!!data.auto_check);
        }
        me.settingUsage = false;
        me.down('#privacy').setHtml(me.privacyHtml(data));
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
            success: function() {
                if (me.destroyed) { return; }
                me.updateData = Ext.apply({}, me.updateData || {});
                me.updateData[key] = value ? 1 : 0;
                me.down('#privacy').setHtml(me.privacyHtml(me.updateData));
            },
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
                    me.settingUsage = true;
                    me.down('#settingsBtn').getMenu().down('#channelStable').setChecked(true);
                    me.settingUsage = false;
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
    return '<div style="flex: 1; min-width: 170px; background: rgba(128,128,128,0.10); border-radius: 8px; padding: 12px;">' +
        '<div style="color: #888; font-size: 0.85em;">' + Ext.htmlEncode(label) + '</div>' +
        '<div style="font-size: 1.1em; font-weight: bold; color: ' + color + ';">' +
        '<i class="fa ' + icon + '"></i> ' + Ext.htmlEncode(text) + '</div></div>';
};

PVE.homelab.hint = function(text, level) {
    var colors = { info: ['rgba(52,152,219,0.14)', '#3498db', 'fa-info-circle'], warn: ['rgba(230,126,34,0.14)', '#e67e22', 'fa-exclamation-triangle'], error: ['rgba(231,76,60,0.14)', '#e74c3c', 'fa-exclamation-circle'] };
    var c = colors[level || 'info'];
    return '<div style="margin-top: 10px; background: ' + c[0] + '; border-left: 4px solid ' + c[1] + '; padding: 8px 12px;">' +
        '<i class="fa ' + c[2] + '"></i> ' + Ext.htmlEncode(text) + '</div>';
};

// Plain text of a failed API2Request. response.htmlStatus is already HTML-encoded, while hint(),
// resultHtml() and Ext.htmlEncode() encode themselves: always pass them this text instead.
PVE.homelab.errText = function(response) {
    var text = Ext.String.htmlDecode(String((response || {}).htmlStatus || '')
        .replace(/<br\s*\/?>/gi, ' ').replace(/<[^>]+>/g, '')).trim();
    if (/not implemented.*\(501\)/.test(text)) {
        return gettext('The plugin on this node is older and does not have this function yet. Update the plugin on this node first.');
    }
    return text || gettext('Error');
};

// After a failed load an empty table must not claim "No entries": hide its empty text until a load succeeds.
PVE.homelab.gridFailed = function(grid, failed) {
    var v = grid.getView();
    if (v.hlEmptyText === undefined) { v.hlEmptyText = v.emptyText; }
    v.emptyText = failed ? '' : v.hlEmptyText;
    v.refresh();
};

// GitHub-style heading anchor: lower case, punctuation removed, spaces -> "-"
PVE.homelab.mdSlug = function(text) {
    return String(text || '')
        .replace(/!?\[([^\]]*)\]\([^)]*\)/g, '$1')
        .replace(/[`*]/g, '')
        .trim()
        .toLowerCase()
        .replace(/[^\p{L}\p{N}\s_-]/gu, '')
        .replace(/\s/g, '-');
};

/*
 * Markdown -> HTML for release notes and the shipped docs. Everything is HTML-escaped first;
 * only headings, lists (nested, numbered), quotes, rules, tables, code blocks, **bold**, *italic*,
 * `code` and links are turned into markup.
 * opts (all optional):
 *   headingOffset  added to the heading level (default 2: "#" -> h3)
 *   anchors        give headings ids (prefix opts.idPrefix) and collect them in opts.toc = []
 *   base           https URL the relative links/images are resolved against (e.g. the GitHub folder)
 *   docLinks       { 'MANUAL.md': 'manual', ... }: links to these files become data-hl-doc links
 * Links: https -> new tab; "#anchor" -> data-hl-anchor (no hash change: PVE uses the URL hash);
 * images are shown as a link (nothing is loaded from other sites).
 */
PVE.homelab.miniMarkdown = function(text, opts) {
    opts = opts || {};
    var offset = opts.headingOffset === undefined ? 2 : opts.headingOffset;
    var prefix = opts.idPrefix || 'hl-md-';
    var used = {};

    var resolve = function(url) {
        if (/^https:\/\//.test(url)) {
            return url;
        }
        if (!opts.base || /^[a-z][a-z0-9+.-]*:/i.test(url)) {
            return null; // other schemes (javascript:, mailto: ...) are dropped
        }
        try {
            var abs = new URL(url, opts.base).href;
            return /^https:\/\//.test(abs) ? abs : null;
        } catch (e) {
            return null;
        }
    };
    var link = function(label, rawUrl) {
        var url = Ext.String.htmlDecode(rawUrl);
        var m;
        if ((m = /^#(.+)$/.exec(url))) {
            return '<a href="#" data-hl-anchor="' + Ext.htmlEncode(prefix + m[1]) + '">' + label + '</a>';
        }
        if (opts.docLinks && (m = /^(?:\.\/|\.\.\/(?:docs\/)?)?([A-Za-z-]+\.md)(?:#(.*))?$/.exec(url)) && opts.docLinks[m[1]]) {
            return '<a href="#" data-hl-doc="' + Ext.htmlEncode(opts.docLinks[m[1]]) + '"' +
                (m[2] ? ' data-hl-anchor="' + Ext.htmlEncode(prefix + m[2]) + '"' : '') + '>' + label + '</a>';
        }
        var abs = resolve(url);
        return abs
            ? '<a href="' + Ext.htmlEncode(abs) + '" target="_blank" rel="noopener noreferrer">' + label + '</a>'
            : label;
    };
    var image = function(alt, rawUrl) {
        var abs = resolve(Ext.String.htmlDecode(rawUrl));
        var text = '<i class="fa fa-picture-o"></i> ' + (alt || gettext('Screenshot'));
        return abs
            ? '<a href="' + Ext.htmlEncode(abs) + '" target="_blank" rel="noopener noreferrer" style="font-size: 12px;">' +
                text + ' (GitHub)</a>'
            : text;
    };
    var inline = function(s) {
        return String(s).split(/(`[^`]+`)/).map(function(part, i) {
            if (i % 2) {
                return '<code>' + Ext.htmlEncode(part.slice(1, -1)) + '</code>';
            }
            return Ext.htmlEncode(part)
                .replace(/!\[([^\]]*)\]\(([^)\s]+)\)/g, function(all, alt, url) { return image(alt, url); })
                .replace(/\[([^\]]+)\]\(([^)\s]+)\)/g, function(all, label, url) { return link(label, url); })
                .replace(/\*\*([^*]+)\*\*/g, '<b style="font-weight: bold;">$1</b>')
                .replace(/(^|[^\w*])\*([^*\s][^*]*?)\*(?!\w)/g, '$1<i>$2</i>');
        }).join('');
    };
    var headingId = function(raw) {
        var id = PVE.homelab.mdSlug(raw);
        if (used[id] !== undefined) {
            used[id]++;
            id += '-' + used[id];
        } else {
            used[id] = 0;
        }
        return id;
    };
    var splitRow = function(line) {
        return line.trim().replace(/^\|/, '').replace(/\|$/, '').split(/(?<!\\)\|/).map(function(c) {
            return c.trim().replace(/\\\|/g, '|');
        });
    };

    var block = function(lines) {
        var out = [];
        var para = [];
        var stack = []; // open lists: { type, indent }
        var blank = false;
        var flushPara = function() {
            if (para.length) {
                out.push('<p style="margin: 0 0 8px 0;">' + inline(para.join(' ')) + '</p>');
                para = [];
            }
        };
        var closeLists = function(minIndent) {
            while (stack.length && stack[stack.length - 1].indent >= minIndent) {
                out.push('</li></' + stack.pop().type + '>');
            }
        };
        var i = 0, m;
        while (i < lines.length) {
            var line = lines[i];
            if ((m = /^(\s*)(```|~~~)/.exec(line))) {
                var ind = m[1].length;
                if (!(stack.length && ind >= 2)) {
                    closeLists(0);
                }
                flushPara();
                var code = [];
                i++;
                while (i < lines.length && !/^\s*(```|~~~)\s*$/.test(lines[i])) {
                    code.push(lines[i].replace(new RegExp('^ {0,' + ind + '}'), ''));
                    i++;
                }
                i++;
                out.push('<pre style="margin: 4px 0 8px 0; padding: 6px 8px; overflow-x: auto;' +
                    ' background: rgba(128,128,128,0.12); border-radius: 4px;">' + Ext.htmlEncode(code.join('\n')) + '</pre>');
                blank = false;
                continue;
            }
            if ((m = /^(#{1,6})\s+(.*?)\s*#*\s*$/.exec(line))) {
                flushPara();
                closeLists(0);
                var lvl = Math.min(m[1].length + offset, 6);
                var idAttr = '';
                if (opts.anchors) {
                    var id = headingId(m[2]);
                    idAttr = ' id="' + Ext.htmlEncode(prefix + id) + '"';
                    if (opts.toc) {
                        opts.toc.push({ level: m[1].length, id: prefix + id, html: inline(m[2]) });
                    }
                }
                out.push('<h' + lvl + idAttr + ' style="margin: 14px 0 6px 0;">' + inline(m[2]) + '</h' + lvl + '>');
            } else if (/^\s*(-{3,}|\*{3,}|_{3,})\s*$/.test(line)) {
                flushPara();
                closeLists(0);
                out.push('<hr>');
            } else if (/^\s*>/.test(line)) {
                flushPara();
                closeLists(0);
                var quote = [];
                while (i < lines.length && /^\s*>/.test(lines[i])) {
                    quote.push(lines[i].replace(/^\s*>\s?/, ''));
                    i++;
                }
                out.push('<blockquote style="margin: 4px 0 10px 0; padding: 4px 12px; border-left: 4px solid rgba(128,128,128,0.45);">' +
                    block(quote) + '</blockquote>');
                blank = false;
                continue;
            } else if (/^\s*\|/.test(line) && i + 1 < lines.length && /^\s*\|?\s*:?-{2,}/.test(lines[i + 1])) {
                flushPara();
                closeLists(0);
                var head = splitRow(line);
                var rows = [];
                i += 2;
                while (i < lines.length && /^\s*\|/.test(lines[i])) {
                    rows.push(splitRow(lines[i]));
                    i++;
                }
                var cell = function(tag, c) {
                    return '<' + tag + ' style="border: 1px solid rgba(128,128,128,0.35); padding: 3px 6px; text-align: left; vertical-align: top;">' +
                        inline(c) + '</' + tag + '>';
                };
                out.push('<table style="border-collapse: collapse; margin: 4px 0 10px 0;"><tr>' +
                    head.map(function(c) { return cell('th', c); }).join('') + '</tr>' +
                    rows.map(function(r) { return '<tr>' + r.map(function(c) { return cell('td', c); }).join('') + '</tr>'; }).join('') +
                    '</table>');
                blank = false;
                continue;
            } else if ((m = /^(\s*)([-*+]|\d+[.)])\s+(.*)$/.exec(line))) {
                flushPara();
                var indent = m[1].length;
                var type = /\d/.test(m[2]) ? 'ol' : 'ul';
                closeLists(indent + 1);
                var top = stack[stack.length - 1];
                if (top && top.indent === indent && top.type !== type) {
                    closeLists(indent);
                    top = stack[stack.length - 1];
                }
                if (top && top.indent === indent) {
                    out.push('</li><li>');
                } else {
                    var start = type === 'ol' && parseInt(m[2], 10) !== 1 ? ' start="' + parseInt(m[2], 10) + '"' : '';
                    out.push('<' + type + start + ' style="margin: 2px 0 8px 0; padding-left: 22px;"><li>');
                    stack.push({ type: type, indent: indent });
                }
                out.push(inline(m[3]));
            } else if (!line.trim()) {
                flushPara();
                if (stack.length) {
                    blank = true;
                }
                i++;
                continue;
            } else if (stack.length && /^\s{2,}\S/.test(line)) {
                out.push((blank ? '<br>' : ' ') + inline(line.trim()));
            } else {
                closeLists(0);
                para.push(line.trim());
            }
            blank = false;
            i++;
        }
        flushPara();
        closeLists(0);
        return out.join('');
    };
    return '<div style="line-height: 1.5;">' + block(String(text || '').replace(/\r/g, '').split('\n')) + '</div>';
};

// Manual in the language of the Proxmox VE GUI: German -> HANDBUCH.md, everything else -> MANUAL.md
PVE.homelab.manualDoc = function() {
    var lang = (Proxmox.Utils.getUiLanguage ? Proxmox.Utils.getUiLanguage() : '') || '';
    return /^de/i.test(lang) ? 'manual-de' : 'manual';
};

PVE.homelab.docInfo = {
    'manual': { title: gettext('User manual'), path: 'docs/MANUAL.md' },
    'manual-de': { title: 'Benutzerhandbuch', path: 'docs/HANDBUCH.md' },
    'test-status': { title: gettext('Test status'), path: 'TESTING-STATUS.md' },
};

/*
 * Window with a document shipped with the plugin (GET plugin-docs: the version installed on the
 * node, works offline). Table of contents on the left, links between the manuals stay in the window.
 */
PVE.homelab.showDoc = function(view, doc, anchor) {
    var win;
    var prefix = 'hl-doc-';
    var load = function(name, target) {
        var info = PVE.homelab.docInfo[name];
        var githubUrl = PVE.homelab.repoUrl + '/blob/main/' + info.path;
        win.docName = name;
        win.setTitle(info.title);
        win.down('#github').setHref(githubUrl);
        var lang = win.down('#lang');
        lang.setHidden(name === 'test-status');
        lang.setValue(name === 'manual-de' ? 'manual-de' : 'manual');
        var content = win.down('#content');
        var toc = win.down('#toc');
        content.setHtml('<i class="fa fa-spinner fa-spin"></i> ' + gettext('Loading...'));
        toc.setHtml('');
        Proxmox.Utils.API2Request({
            url: PVE.homelab.api(view, 'plugin-docs'),
            method: 'GET',
            params: { doc: name },
            success: function(response) {
                if (win.destroyed || win.docName !== name) { return; }
                var entries = [];
                var base = PVE.homelab.repoUrl + '/blob/main/' + info.path.replace(/[^/]*$/, '');
                var html = PVE.homelab.miniMarkdown(response.result.data.text, {
                    headingOffset: 0,
                    anchors: true,
                    idPrefix: prefix,
                    toc: entries,
                    base: base,
                    docLinks: { 'MANUAL.md': 'manual', 'HANDBUCH.md': 'manual-de', 'TESTING-STATUS.md': 'test-status' },
                });
                content.setHtml('<div style="max-width: 900px;">' + html + '</div>');
                toc.setHtml(entries.filter(function(e) { return e.level >= 2 && e.level <= 3; }).map(function(e) {
                    return '<div style="padding: 2px 0 2px ' + (e.level === 3 ? 18 : 4) + 'px;' +
                        (e.level === 2 ? ' margin-top: 6px; font-weight: bold;' : '') + '">' +
                        '<a href="#" data-hl-anchor="' + Ext.htmlEncode(e.id) + '">' + e.html.replace(/<a [^>]*>|<\/a>/g, '') + '</a></div>';
                }).join(''));
                content.body.dom.scrollTop = 0;
                if (target) { scrollTo(target); }
            },
            failure: function(response) {
                if (win.destroyed) { return; }
                content.setHtml(PVE.homelab.hint(
                    gettext('The document could not be loaded from the node (older plugin version on this node?).') + ' ' +
                    PVE.homelab.errText(response), 'warn') +
                    '<p style="margin-top: 10px;"><a href="' + Ext.htmlEncode(githubUrl) + '" target="_blank" rel="noopener noreferrer">' +
                    gettext('Open on GitHub') + '</a></p>');
            },
        });
    };
    var scrollTo = function(id) {
        var el = win.down('#content').body.dom.querySelector('[id="' + String(id).replace(/["\\]/g, '') + '"]');
        if (el) { el.scrollIntoView({ block: 'start' }); }
    };
    var onClick = function(e, target) {
        var docAttr = target.getAttribute('data-hl-doc');
        var anchorAttr = target.getAttribute('data-hl-anchor');
        e.preventDefault();
        if (docAttr && docAttr !== win.docName) {
            load(docAttr, anchorAttr);
        } else if (anchorAttr) {
            scrollTo(anchorAttr);
        }
    };
    win = Ext.create('Ext.window.Window', {
        title: PVE.homelab.docInfo[doc].title,
        modal: true,
        width: Math.min(1250, Ext.getBody().getViewSize().width - 40),
        height: Math.max(400, Ext.getBody().getViewSize().height - 80),
        layout: 'border',
        maximizable: true,
        items: [
            {
                region: 'west',
                itemId: 'toc',
                width: 270,
                split: true,
                collapsible: true,
                header: false,
                scrollable: true,
                bodyPadding: '6 10',
                html: '',
                listeners: {
                    click: { element: 'body', delegate: 'a[data-hl-anchor], a[data-hl-doc]', fn: onClick },
                },
            },
            {
                region: 'center',
                itemId: 'content',
                scrollable: true,
                bodyPadding: '8 20',
                html: '',
                listeners: {
                    click: { element: 'body', delegate: 'a[data-hl-anchor], a[data-hl-doc]', fn: onClick },
                },
            },
        ],
        tbar: [
            {
                xtype: 'segmentedbutton',
                itemId: 'lang',
                items: [
                    { text: 'English', value: 'manual' },
                    { text: 'Deutsch', value: 'manual-de' },
                ],
                listeners: {
                    change: function(btn, value) {
                        if (value && value !== win.docName && win.docName !== 'test-status') { load(value); }
                    },
                },
            },
            '->',
            {
                xtype: 'component',
                html: '<span style="color: #888; font-size: 12px;">' +
                    Ext.htmlEncode(gettext('Shipped with the installed version. Screenshots: on GitHub.')) + '</span>',
            },
        ],
        buttons: [
            { xtype: 'button', itemId: 'github', text: gettext('Open on GitHub'), iconCls: 'fa fa-external-link', hrefTarget: '_blank', href: PVE.homelab.repoUrl },
            '->',
            { text: gettext('Close'), handler: function() { win.close(); } },
        ],
    });
    win.show();
    load(doc, anchor);
    return win;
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
            { xtype: 'component', itemId: 'addrInfo', margin: '0 0 10 155', style: 'color: #888; font-size: 0.9em;', html: '' },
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
        html: '<pre style="font-family: monospace; font-size: 12px; background: rgba(128,128,128,0.10); border: 1px solid rgba(128,128,128,0.3); ' +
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
                if (e && e.state === 'failed') {
                    setInfo(PVE.homelab.hint(gettext('The automatic rollback ran, but not every step worked. Check the host on the console.') +
                        (e.errors ? ' ' + e.errors : ''), 'error'));
                    showClose();
                    win.result = 'unknown';
                } else if (!e || e.state === 'reverted') {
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
