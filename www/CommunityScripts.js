/*
 * Hotte Lab Tools for Proxmox VE - Community Scripts
 *
 * Read-only catalog of the community-scripts/ProxmoxVE project (MIT licensed,
 * https://community-scripts.org). The tab lists the scripts and builds the
 * install command shown on the project website. It NEVER runs anything: the
 * user copies the command and pastes it into the node shell (button "Open
 * Shell"), after reading the script. Scripts run as root on the host.
 *
 * Integrates into: Node -> "Hotte Lab Tools" -> "Community Scripts"
 * API endpoints: GET /nodes/{node}/homelab-tools/community-scripts[?force=1][&source=index|github],
 *                GET .../community-scripts-details?type=..&slug=.. (header of one script)
 *
 * Catalog data and logos come from third parties: logos are hotlinked by the
 * browser (selfh.st icons via jsdelivr) and loaded lazily, nothing is bundled.
 */

PVE.homelab.communityScripts = {
    typeLabels: { lxc: 'LXC', vm: 'VM', addon: 'Add-on', pve: 'PVE tool', turnkey: 'TurnKey', other: gettext('Other') },

    noteStyles: {
        info: ['rgba(52,152,219,0.14)', '#3498db', 'fa-info-circle'],
        warning: ['#fff8e6', '#e67e22', 'fa-exclamation-triangle'],
        danger: ['#ffeaea', '#e74c3c', 'fa-exclamation-circle'],
    },

    // Only http(s) URLs are ever put into href/src
    safeUrl: function(url) {
        return /^https?:\/\/[^\s<>"'`\\]+$/.test(url || '') ? url : '';
    },

    // Logos are loaded by the browser: only https from the hosts the catalog normally uses
    // (no mixed content, no arbitrary third-party hosts seeing the admin's IP).
    logoUrl: function(url) {
        var u = PVE.homelab.communityScripts.safeUrl(url);
        var m = /^https:\/\/([^/:?#]+)\//.exec(u);
        var hosts = ['cdn.jsdelivr.net', 'raw.githubusercontent.com', 'avatars.githubusercontent.com', 'github.com'];
        return m && hosts.indexOf(m[1].toLowerCase()) !== -1 ? u : '';
    },

    link: function(url, text) {
        var u = PVE.homelab.communityScripts.safeUrl(url);
        if (!u) {
            return '';
        }
        return '<a href="' + Ext.htmlEncode(u) + '" target="_blank" rel="noopener noreferrer">' +
            '<i class="fa fa-external-link"></i> ' + Ext.htmlEncode(text) + '</a>';
    },

    formatRam: function(mb) {
        if (!mb) {
            return '';
        }
        return mb >= 1024 ? (Math.round(mb / 102.4) / 10) + ' GB' : mb + ' MB';
    },

    formatDisk: function(gb) {
        return gb ? gb + ' GB' : '';
    },

    // URL of the script a command downloads (for the "review" link); '' if the command has an unexpected form
    scriptUrl: function(command) {
        var m = /curl -fsSL (https:\/\/raw\.githubusercontent\.com\/community-scripts\/ProxmoxVED?\/main\/[a-z0-9._\/-]+\.sh)\)"$/.exec(command || '');
        return m ? m[1] : '';
    },

    copyText: function(text, done) {
        var fallback = function() {
            var ta = document.createElement('textarea');
            ta.value = text;
            ta.setAttribute('readonly', '');
            ta.style.position = 'fixed';
            ta.style.top = '-1000px';
            document.body.appendChild(ta);
            ta.select();
            var ok = false;
            try {
                ok = document.execCommand('copy');
            } catch (e) {
                ok = false;
            }
            document.body.removeChild(ta);
            done(ok);
        };
        if (navigator.clipboard && navigator.clipboard.writeText) {
            navigator.clipboard.writeText(text).then(function() { done(true); }, fallback);
        } else {
            fallback();
        }
    },
};

Ext.define('PVE.homelab.CommunityScriptsPanel', {
    extend: 'Ext.panel.Panel',
    alias: 'widget.pveHomelabCommunityScripts',

    title: gettext('Community Scripts'),
    layout: 'border',

    // current selection / filter state
    selected: null,
    variantId: 'default',

    dockedItems: [{
        xtype: 'component',
        dock: 'top',
        itemId: 'warning',
        padding: '10 15',
        style: 'background: #fff3cd; border-bottom: 3px solid #e67e22; color: #5c3b00;',
        html: '<div style="font-size: 1.15em; font-weight: bold;"><i class="fa fa-exclamation-triangle"></i> ' +
            Ext.htmlEncode(gettext('Third-party scripts - they run as root on this Proxmox host.')) + '</div>' +
            '<div style="margin-top: 4px;">' +
            Ext.htmlEncode(gettext('Read the script before you run it (see "Review script"), take a backup or snapshot first and only run what you understand. ' +
                'Hotte Lab Tools never runs scripts for you: copy the command and run it in the node shell. ' +
                'This plugin is not affiliated with the community-scripts project; catalog data and scripts: community-scripts.org (MIT license).')) +
            '</div>',
    }],

    tbar: [
        { text: gettext('Refresh catalog'), iconCls: 'fa fa-refresh', itemId: 'refreshBtn' },
        '-',
        { xtype: 'tbtext', text: gettext('Source') + ':' },
        {
            xtype: 'segmentedbutton',
            itemId: 'sourceBtn',
            allowMultiple: false,
            allowDepress: false,
            items: [
                { text: 'community-scripts.org', value: 'index',
                    tooltip: gettext('Scripts index of community-scripts.org: names, types, status (disabled scripts are marked) and resources. Details are read from the script when you select it.') },
                { text: gettext('GitHub file list'), value: 'github',
                    tooltip: gettext('Names and install commands from the file list of the GitHub repository. No disabled flags; details are read from the script when you select it.') },
            ],
        },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
    ],

    initComponent: function() {
        var me = this;
        var cs = PVE.homelab.communityScripts;
        me.filters = { text: '', type: '', category: '', showDisabled: false };

        me.scriptStore = Ext.create('Ext.data.Store', {
            fields: ['slug', 'name', 'description', 'type', 'categories', 'logo', 'website', 'documentation', 'page',
                'port', 'updateable', 'privileged', 'default_user', 'default_passwd', 'execute_in', 'notes',
                'resources', 'cpu', 'ram', 'hdd', 'version', 'updated', 'variants', 'disabled', 'disable_message', 'dev', 'cat_text', 'source_url'],
            sorters: [{ property: 'name', direction: 'ASC', transform: function(v) { return String(v).toLowerCase(); } }],
            data: [],
        });

        me.categoryStore = Ext.create('Ext.data.Store', {
            fields: ['name', 'count', 'key'],
            data: [],
        });

        var applyFilters = function() {
            var f = me.filters;
            var q = f.text.toLowerCase();
            me.scriptStore.clearFilter(true);
            me.scriptStore.filterBy(function(r) {
                var d = r.data;
                if (!f.showDisabled && d.disabled) {
                    return false;
                }
                if (f.type && d.type !== f.type) {
                    return false;
                }
                if (f.category && d.categories.indexOf(f.category) < 0) {
                    return false;
                }
                if (q) {
                    var hay = (d.name + ' ' + d.slug + ' ' + d.description + ' ' + d.cat_text).toLowerCase();
                    return hay.indexOf(q) >= 0;
                }
                return true;
            });
            me.updateCount();
        };
        me.applyFilters = applyFilters;

        me.items = [
            {
                region: 'west',
                xtype: 'panel',
                width: 230,
                split: true,
                layout: { type: 'vbox', align: 'stretch' },
                bodyPadding: 8,
                items: [
                    {
                        xtype: 'textfield',
                        emptyText: gettext('Search...'),
                        itemId: 'search',
                        enableKeyEvents: true,
                        triggers: { clear: { cls: 'x-form-clear-trigger', hidden: true, handler: function(f) { f.setValue(''); } } },
                        listeners: {
                            change: function(f, v) {
                                f.getTrigger('clear').setVisible(!!v);
                                me.filters.text = v || '';
                                me.filterTask.delay(200);
                            },
                        },
                    },
                    {
                        xtype: 'combobox',
                        itemId: 'typeFilter',
                        margin: '8 0 0 0',
                        editable: false,
                        queryMode: 'local',
                        displayField: 'label',
                        valueField: 'value',
                        value: '',
                        store: {
                            fields: ['value', 'label'],
                            data: [
                                { value: '', label: gettext('All types') },
                                { value: 'lxc', label: 'LXC' },
                                { value: 'vm', label: 'VM' },
                                { value: 'addon', label: gettext('Add-on') },
                                { value: 'pve', label: gettext('PVE tool') },
                                { value: 'turnkey', label: 'TurnKey' },
                            ],
                        },
                        listeners: {
                            change: function(f, v) {
                                me.filters.type = v || '';
                                applyFilters();
                            },
                        },
                    },
                    {
                        xtype: 'checkbox',
                        boxLabel: gettext('Show disabled scripts'),
                        margin: '4 0 0 0',
                        listeners: {
                            change: function(f, v) {
                                me.filters.showDisabled = !!v;
                                applyFilters();
                            },
                        },
                    },
                    {
                        xtype: 'grid',
                        itemId: 'categories',
                        flex: 1,
                        margin: '8 0 0 0',
                        hideHeaders: true,
                        store: me.categoryStore,
                        viewConfig: { deferEmptyText: false },
                        columns: [{
                            dataIndex: 'name',
                            flex: 1,
                            renderer: function(v, m, r) {
                                return Ext.htmlEncode(v) + ' <span style="color: #888;">(' + r.data.count + ')</span>';
                            },
                        }],
                        listeners: {
                            selectionchange: function(sm, recs) {
                                me.filters.category = recs.length ? (recs[0].data.key || '') : '';
                                applyFilters();
                            },
                        },
                    },
                ],
            },
            {
                region: 'center',
                xtype: 'grid',
                itemId: 'scripts',
                store: me.scriptStore,
                viewConfig: { stripeRows: true, deferEmptyText: false },
                emptyText: gettext('No scripts match the filter.'),
                columns: [
                    {
                        text: gettext('Name'), dataIndex: 'name', flex: 2, minWidth: 160,
                        renderer: function(v, m, r) {
                            var logo = cs.logoUrl(r.data.logo);
                            var img = logo ? '<img src="' + Ext.htmlEncode(logo) + '" loading="lazy" referrerpolicy="no-referrer" ' +
                                'width="20" height="20" style="vertical-align: middle; margin-right: 6px;" ' +
                                'onerror="this.style.visibility=\'hidden\'">' : '<span style="display: inline-block; width: 26px;"></span>';
                            var flags = '';
                            if (r.data.disabled) {
                                flags += ' <span style="color: #e74c3c;" title="' + Ext.htmlEncode(gettext('Disabled')) + '"><i class="fa fa-ban"></i></span>';
                            }
                            if (r.data.dev) {
                                flags += ' <span style="color: #e67e22;" title="' + Ext.htmlEncode(gettext('Development version')) + '"><i class="fa fa-flask"></i></span>';
                            }
                            return img + Ext.htmlEncode(v) + flags;
                        },
                    },
                    {
                        text: gettext('Type'), dataIndex: 'type', width: 80,
                        renderer: function(v) { return Ext.htmlEncode(cs.typeLabels[v] || v); },
                    },
                    {
                        text: 'CPU', dataIndex: 'cpu', width: 55, align: 'right',
                        renderer: function(v) { return v || ''; },
                    },
                    {
                        text: 'RAM', dataIndex: 'ram', width: 75, align: 'right',
                        renderer: function(v) { return Ext.htmlEncode(cs.formatRam(v)); },
                    },
                    {
                        text: gettext('Disk'), dataIndex: 'hdd', width: 75, align: 'right',
                        renderer: function(v) { return Ext.htmlEncode(cs.formatDisk(v)); },
                    },
                ],
                listeners: {
                    selectionchange: function(sm, recs) {
                        me.showScript(recs.length ? recs[0] : null);
                    },
                },
            },
            {
                region: 'east',
                xtype: 'panel',
                itemId: 'detail',
                width: 470,
                split: true,
                scrollable: true,
                bodyPadding: 12,
                items: [
                    {
                        xtype: 'component',
                        itemId: 'info',
                        html: '<span style="color: #888;">' + Ext.htmlEncode(gettext('Select a script to see details and the install command.')) + '</span>',
                    },
                    {
                        xtype: 'container',
                        itemId: 'commandBox',
                        hidden: true,
                        items: [
                            {
                                xtype: 'segmentedbutton',
                                itemId: 'variants',
                                margin: '10 0 6 0',
                                hidden: true,
                                allowMultiple: false,
                                allowDepress: false,
                                items: [],
                            },
                            { xtype: 'component', itemId: 'command', margin: '6 0 0 0', html: '' },
                            {
                                xtype: 'container',
                                layout: { type: 'hbox' },
                                margin: '8 0 0 0',
                                items: [
                                    { xtype: 'button', itemId: 'copyBtn', text: gettext('Copy command'), iconCls: 'fa fa-clipboard', margin: '0 8 0 0' },
                                    { xtype: 'button', itemId: 'shellBtn', text: gettext('Open Shell'), iconCls: 'fa fa-terminal' },
                                ],
                            },
                            { xtype: 'component', itemId: 'cmdHint', margin: '8 0 0 0', html: '' },
                        ],
                    },
                ],
            },
        ];

        me.filterTask = Ext.create('Ext.util.DelayedTask', applyFilters);

        me.callParent();

        me.source = Ext.state.Manager.get('hotte-cs-source') === 'github' ? 'github' : 'index';
        me.details = {};
        var srcBtn = me.down('#sourceBtn');
        srcBtn.setValue(me.source);
        srcBtn.on('change', function(b, v) {
            if (v && v !== me.source) {
                me.source = v;
                Ext.state.Manager.set('hotte-cs-source', v);
                me.load(false);
            }
        });
        me.down('#refreshBtn').setHandler(function() { me.load(true); });
        me.down('#copyBtn').setHandler(function() { me.copyCommand(); });

        var shell = me.down('#shellBtn');
        shell.setHandler(function() { me.openShell(); });
        if (!PVE.homelab.hasCap('nodes', 'Sys.Console')) {
            shell.setDisabled(true);
            shell.setTooltip(gettext('Requires the Sys.Console privilege'));
        }

        me.on('afterrender', function() { me.load(false); }, me, { single: true });
        me.on('destroy', function() { me.filterTask.cancel(); });
    },

    updateCount: function() {
        var me = this;
        var total = me.scriptStore.getData().getSource() ? me.scriptStore.getData().getSource().length : me.scriptStore.getCount();
        me.down('#scripts').setTitle(Ext.String.format(gettext('{0} of {1} scripts'), me.scriptStore.getCount(), total));
    },

    load: function(force) {
        var me = this;
        var status = me.down('#statusBar');
        status.setHtml('<i class="fa fa-spinner fa-spin"></i> ' + Ext.htmlEncode(gettext('Loading...')));
        Proxmox.Utils.API2Request({
            url: PVE.homelab.api(me, 'community-scripts'),
            method: 'GET',
            params: Ext.apply({ source: me.source || 'index' }, force ? { force: 1 } : {}),
            timeout: 180000,
            success: function(response) {
                var d = response.result.data || {};
                me.setCatalog(d);
            },
            failure: function(response) {
                status.setHtml(PVE.homelab.resultHtml(false, PVE.homelab.errText(response)));
            },
        });
    },

    setCatalog: function(d) {
        var me = this;
        var scripts = (d.scripts || []).map(function(s) {
            s.cat_text = (s.categories || []).join(', ');
            s.categories = s.categories || [];
            s.resources = s.resources || {};
            s.cpu = s.resources.cpu || 0;
            s.ram = s.resources.ram || 0;
            s.hdd = s.resources.hdd || 0;
            s.variants = s.variants || [];
            s.notes = s.notes || [];
            return s;
        });
        me.scriptStore.loadData(scripts);

        var cats = [{ name: gettext('All categories'), count: scripts.length, key: '' }];
        (d.categories || []).forEach(function(c) {
            cats.push({ name: c.name, count: c.count, key: c.name });
        });
        me.categoryStore.loadData(cats);
        var grid = me.down('#categories');
        grid.getSelectionModel().select(0, false, true);
        me.filters.category = '';
        me.applyFilters();

        var html = Ext.htmlEncode(Ext.String.format(gettext('{0} scripts'), d.total || scripts.length));
        if (d.fetched) {
            html += ' &middot; ' + Ext.htmlEncode(gettext('catalog from') + ' ' + PVE.homelab.formatTime(d.fetched));
        }
        html += ' &middot; ' + Ext.htmlEncode(d.source_kind === 'github' ? gettext('GitHub file list') : gettext('Data: community-scripts.org'));
        if (d.stale) {
            html += ' &middot; <span style="color: #e67e22;"><i class="fa fa-exclamation-triangle"></i> ' +
                Ext.htmlEncode(gettext('could not refresh, showing cached data') + (d.error ? ': ' + d.error : '')) + '</span>';
        } else if (d.error) {
            html += ' &middot; <span style="color: #e74c3c;"><i class="fa fa-exclamation-circle"></i> ' + Ext.htmlEncode(gettext('could not load')) + '</span>';
        }
        me.down('#statusBar').setHtml(html);
        me.catalogInfo = d;
        me.showScript(null);
    },

    // explanation above the details when the catalog could not be loaded or comes from GitHub
    sourceNotice: function() {
        var me = this;
        var d = me.catalogInfo || {};
        var site = '<a href="https://community-scripts.org/scripts" target="_blank" rel="noopener noreferrer">community-scripts.org</a>';
        if (d.error && !(d.scripts || []).length) {
            return '<div style="margin-bottom: 12px;">' + PVE.homelab.hint(gettext('Could not load the catalog') + ': ' + d.error, 'error') +
                '<div style="margin-top: 6px;">' + site + '</div></div>';
        }
        if (d.source_kind === 'github') {
            return '<div style="margin-bottom: 12px;">' + PVE.homelab.hint(gettext('Source: file list of the GitHub repository community-scripts/ProxmoxVE. Only names and install commands - disabled scripts are not marked.'), 'info') + '</div>';
        }
        return '<div style="margin-bottom: 12px; color: #888;">' + Ext.htmlEncode(gettext('Catalog data: scripts index of community-scripts.org (MIT license).')) + ' ' + site + '</div>';
    },

    // details from the header of the script (website, upstream repository, tags, OS ...), loaded once per script
    loadDetails: function(d) {
        var me = this;
        var key = d.type + '/' + d.slug;
        if (me.details[key]) {
            return;
        }
        me.details[key] = { loading: true };
        Proxmox.Utils.API2Request({
            url: PVE.homelab.api(me, 'community-scripts-details'),
            method: 'GET',
            params: { type: d.type, slug: d.slug },
            timeout: 60000,
            success: function(response) {
                me.details[key] = response.result.data || {};
                if (!me.isDestroyed && me.selected && me.selected.type + '/' + me.selected.slug === key) {
                    me.renderInfo();
                }
            },
            failure: function(response) {
                me.details[key] = { error: PVE.homelab.errText(response) };
                if (!me.isDestroyed && me.selected && me.selected.type + '/' + me.selected.slug === key) {
                    me.renderInfo();
                }
            },
        });
    },

    renderInfo: function() {
        var me = this;
        var cs = PVE.homelab.communityScripts;
        var d = me.selected;
        if (!d) {
            return;
        }
        var det = me.details[d.type + '/' + d.slug] || {};
        var title = d.name === d.slug && det.app ? det.app : d.name;
        var h = [];
        var logo = cs.logoUrl(d.logo);
        h.push('<div style="display: flex; align-items: center; gap: 10px;">');
        if (logo) {
            h.push('<img src="' + Ext.htmlEncode(logo) + '" loading="lazy" referrerpolicy="no-referrer" width="40" height="40" onerror="this.style.display=\'none\'">');
        }
        h.push('<div><div style="font-size: 1.3em; font-weight: bold;">' + Ext.htmlEncode(title) + '</div>');
        h.push('<div style="color: #888;">' + Ext.htmlEncode(cs.typeLabels[d.type] || d.type) + '</div></div></div>');

        if (d.disabled) {
            h.push(PVE.homelab.hint(d.disable_message || gettext('This script is disabled upstream - do not install it. See its page on community-scripts.org.'), 'error'));
        }
        if (det.found === 0) {
            h.push(PVE.homelab.hint(gettext('Listed upstream, but there is no script file in the repository (yet) - the command will fail.'), 'warn'));
        }
        if (det.github_description) {
            // not the text of community-scripts: say where it comes from
            h.push('<p style="margin: 10px 0 2px 0;">' + Ext.htmlEncode(det.github_description) + '</p>' +
                '<div style="color: #888; font-size: 0.9em;">' + Ext.htmlEncode(gettext('Description from the GitHub page of the project')) +
                (cs.safeUrl(det.github) ? ' (' + cs.link(det.github, det.github.replace(/^https:\/\/github\.com\//, '')) + ')' : '') + '</div>');
        }

        var facts = [];
        var r = d.resources || {};
        var cpu = r.cpu || det.cpu, ram = r.ram || det.ram, hdd = r.hdd || det.disk;
        if (cpu || ram || hdd) {
            facts.push([gettext('Resources'), [cpu ? cpu + ' CPU' : '', cs.formatRam(ram), hdd ? hdd + ' GB' : ''].filter(Boolean).join(' / ')]);
        }
        if (det.os) {
            facts.push([gettext('OS'), det.os + (det.version ? ' ' + det.version : '')]);
        }
        if (det.web_scheme) {
            facts.push([gettext('Web interface'), det.web_scheme + '://<' + gettext('IP of the guest') + '>' +
                (det.web_port ? ':' + det.web_port : '') + (det.web_path || '')]);
        }
        if (det.unprivileged === 1 || det.unprivileged === 0) {
            facts.push([gettext('Container'), det.unprivileged ? gettext('unprivileged') : gettext('privileged')]);
        }
        if (det.arm64 === 1) {
            facts.push([gettext('Architecture'), gettext('amd64, also arm64')]);
        }
        if (det.fetched && d.type === 'lxc') {
            facts.push([gettext('Updatable'), det.updatable ? gettext('yes (run the update command inside the guest)') : gettext('no')]);
        }
        if ((det.tags || []).length) {
            facts.push([gettext('Tags'), det.tags.join(', ')]);
        }
        if (det.author) {
            facts.push([gettext('Script author'), det.author]);
        }
        h.push('<table style="border-spacing: 0 3px; margin-top: 10px;">' + facts.map(function(f) {
            return '<tr><td style="color: #888; padding-right: 12px; vertical-align: top;">' + Ext.htmlEncode(f[0]) + '</td><td>' + Ext.htmlEncode(f[1]) + '</td></tr>';
        }).join('') + '</table>');
        if (det.loading) {
            h.push('<div style="color: #888; margin-top: 6px;"><i class="fa fa-spinner fa-spin"></i> ' + Ext.htmlEncode(gettext('Reading details from the script...')) + '</div>');
        } else if (det.error) {
            h.push('<div style="color: #888; margin-top: 6px;">' + Ext.htmlEncode(gettext('Details not available') + ': ' + det.error) + '</div>');
        } else if (det.fetched) {
            h.push('<div style="color: #888; margin-top: 6px; font-size: 0.9em;">' + Ext.htmlEncode(gettext('Details read from the script itself.')) + '</div>');
        }

        var links = [cs.link(det.website, gettext('Website')), cs.link(det.github, gettext('Project on GitHub')),
            cs.link(d.page, d.source_url ? gettext('community-scripts.org (guessed from the file name)') : 'community-scripts.org'),
            cs.link(d.source_url || det.script_url, gettext('Script on GitHub'))].filter(Boolean);
        if (d.source_url) {
            h.push(PVE.homelab.hint(gettext('From the GitHub file list: disabled scripts are not marked and upstream notes are missing. Check the page on community-scripts.org and read the script before you run it.'), 'warn'));
        } else {
            h.push('<div style="color: #888; margin-top: 8px;">' + Ext.htmlEncode(det.github_description
                ? gettext('Notes and default logins: see the page on community-scripts.org.')
                : gettext('Description, notes and default logins: see the page on community-scripts.org.')) + '</div>');
        }
        h.push('<p style="margin: 12px 0 0 0;">' + links.join(' &nbsp; ') + '</p>');
        me.down('#info').setHtml(h.join(''));
    },

    showScript: function(rec) {
        var me = this;
        var info = me.down('#info');
        var box = me.down('#commandBox');
        me.selected = rec ? rec.data : null;

        if (!rec) {
            info.setHtml(me.sourceNotice() +
                '<span style="color: #888;">' + Ext.htmlEncode(gettext('Select a script to see details and the install command.')) + '</span>');
            box.hide();
            return;
        }
        var d = rec.data;
        me.loadDetails(d);
        me.renderInfo();

        // command section
        var bar = me.down('#variants');
        bar.removeAll();
        if (!d.variants.length) {
            box.hide();
            return;
        }
        me.variantId = d.variants[0].id;
        if (d.variants.length > 1) {
            d.variants.forEach(function(v, i) {
                bar.add({
                    text: v.label,
                    pressed: i === 0,
                    variantId: v.id,
                    handler: function(btn) {
                        me.variantId = btn.variantId;
                        me.renderCommand();
                    },
                });
            });
            bar.show();
        } else {
            bar.hide();
        }
        box.show();
        me.renderCommand();
    },

    currentVariant: function() {
        var me = this;
        if (!me.selected) {
            return null;
        }
        var found = null;
        me.selected.variants.forEach(function(v) {
            if (v.id === me.variantId) {
                found = v;
            }
        });
        return found || me.selected.variants[0] || null;
    },

    renderCommand: function() {
        var me = this;
        var cs = PVE.homelab.communityScripts;
        var v = me.currentVariant();
        if (!v) {
            return;
        }
        me.down('#command').setHtml('<pre style="margin: 0; font-family: monospace; font-size: 0.95em; white-space: pre-wrap; ' +
            'word-break: break-all; background: #1e1e1e; color: #e8e8e8; padding: 10px; border-radius: 4px; user-select: all;">' +
            Ext.htmlEncode(v.command) + '</pre>');
        var hint = [];
        var url = cs.scriptUrl(v.command);
        if (url) {
            hint.push(cs.link(url, gettext('Review script')));
        }
        var text = gettext('Paste the command into the node shell (as root) and follow the questions of the script. ' +
            'The shell opens in a new window; nothing is started automatically.');
        me.down('#cmdHint').setHtml('<div style="color: #888;">' + Ext.htmlEncode(text) + '</div>' +
            (hint.length ? '<div style="margin-top: 6px;">' + hint.join('') + '</div>' : ''));
    },

    copyCommand: function() {
        var me = this;
        var v = me.currentVariant();
        if (!v) {
            return;
        }
        PVE.homelab.communityScripts.copyText(v.command, function(ok) {
            me.showCommandWindow(v.command, ok, false);
        });
    },

    // Opens the node shell and copies the command (the plugin never runs it itself).
    openShell: function() {
        var me = this;
        var node = PVE.homelab.getNode(me);
        var v = me.currentVariant();
        var open = function() { PVE.Utils.openDefaultConsoleWindow(true, 'shell', undefined, node, undefined); };
        if (!v) {
            open();
            return;
        }
        // copy first: the clipboard needs the focus of this page, the shell opens a new window
        PVE.homelab.communityScripts.copyText(v.command, function(ok) {
            open();
            me.showCommandWindow(v.command, ok, true);
        });
    },

    // Shows the command selected for a manual Ctrl+C (also when copying worked) and how to paste
    // it into the xterm.js shell, where Ctrl+V usually does not paste.
    showCommandWindow: function(command, copied, shellOpened) {
        var lines = [
            copied
                ? gettext('The command was copied to the clipboard.')
                : gettext('The browser did not allow copying automatically (e.g. blocked by an extension). The command below is selected: press Ctrl+C.'),
            gettext('Paste it in the node shell with right-click → Paste, Shift+Insert or Ctrl+Shift+V (Ctrl+V usually does not work there), then press Enter.'),
        ];
        if (!shellOpened) {
            lines.push(gettext('Open the shell with "Open Shell" or via the node → Shell.'));
        }
        var win = Ext.create('Ext.window.Window', {
            title: gettext('Run the script in the node shell'),
            modal: true,
            width: 640,
            bodyPadding: 12,
            items: [
                {
                    xtype: 'component',
                    html: lines.map(function(l) { return '<p style="margin: 0 0 8px 0;">' + Ext.htmlEncode(l) + '</p>'; }).join(''),
                },
                {
                    xtype: 'textarea', itemId: 'cmd', value: command, readOnly: true, width: '100%', height: 70,
                    fieldStyle: 'font-family: monospace; font-size: 12px;',
                    listeners: { focus: function(f) { f.selectText(); } },
                },
            ],
            buttons: [{ text: gettext('Close'), handler: function() { win.close(); } }],
            listeners: {
                show: function() {
                    var f = win.down('#cmd');
                    Ext.defer(function() { f.focus(); f.selectText(); }, 50);
                },
            },
        });
        win.show();
    },
});

Ext.define('PVE.homelab.CommunityScriptsTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabCommunityScripts',
            title: gettext('Community Scripts'),
            iconCls: 'fa fa-download',
            itemId: 'homelab-community-scripts',
        });
    },
});
