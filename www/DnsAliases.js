/*
 * Hotte Lab Tools for Proxmox VE - DNS Aliases
 *
 * Aliases of the PVE firewall only take addresses. This tab ties a datacenter alias to
 * a DNS name (e.g. dyndns); a timer keeps the address up to date. Firewall rules use the
 * alias as usual.
 *
 * Integrates into: Node -> "Hotte Lab Tools" -> "DNS Aliases"
 * API endpoints: GET dns-aliases, POST/DELETE dns-alias, POST dns-alias-run
 */

Ext.define('PVE.homelab.DnsAliasesPanel', {
    extend: 'Ext.grid.Panel',
    alias: 'widget.pveHomelabDnsAliases',

    viewConfig: { stripeRows: true, deferEmptyText: false },
    emptyText: gettext('No alias follows a DNS name yet.'),

    store: {
        fields: ['alias', 'host', 'family', 'private', 'ip', 'cidr', 'changed', 'error', 'error_since', 'exists', 'refs'],
        sorters: ['alias'],
        data: [],
    },

    columns: [
        {
            text: gettext('Alias'), dataIndex: 'alias', flex: 1,
            renderer: function(v) { return '<b>' + Ext.htmlEncode(v) + '</b><br><span style="color: #888;">dc/' + Ext.htmlEncode(v) + '</span>'; },
        },
        { text: gettext('DNS name'), dataIndex: 'host', flex: 2, renderer: Ext.htmlEncode },
        {
            text: gettext('Current address'), dataIndex: 'cidr', flex: 1, minWidth: 140,
            renderer: function(v) { return v ? Ext.htmlEncode(v) : '<span style="color: #999;">-</span>'; },
        },
        {
            text: gettext('Last change'), dataIndex: 'changed', width: 150,
            renderer: function(v) { return v ? Ext.htmlEncode(PVE.homelab.formatTime(v)) : '-'; },
        },
        {
            text: gettext('Used in'), dataIndex: 'refs', flex: 1,
            renderer: function(v) {
                return (v || []).length ? Ext.htmlEncode(v.map(function(r) { return r.file + ' (' + r.count + ')'; }).join(', '))
                    : '<span style="color: #999;">' + Ext.htmlEncode(gettext('no rule yet')) + '</span>';
            },
        },
        {
            text: gettext('Status'), dataIndex: 'error', flex: 2,
            renderer: function(v, meta, r) {
                if (!v) {
                    return '<i class="fa fa-check" style="color: #27ae60;"></i> ' + Ext.htmlEncode(gettext('OK'));
                }
                meta.tdAttr = 'data-qtip="' + Ext.htmlEncode(Ext.htmlEncode(v)) + '"';
                return '<span style="color: #e74c3c;"><i class="fa fa-exclamation-circle"></i> ' + Ext.htmlEncode(v) + '</span>' +
                    (r.data.exists ? '<br><span style="color: #888;">' + Ext.htmlEncode(gettext('last address stays active, since') + ' ' +
                        PVE.homelab.formatTime(r.data.error_since)) + '</span>' : '');
            },
        },
    ],

    tbar: [
        { text: gettext('Refresh'), iconCls: 'fa fa-refresh', handler: 'onRefresh' },
        '-',
        { text: gettext('Add'), itemId: 'addBtn', iconCls: 'fa fa-plus-circle', handler: 'onAdd' },
        { text: gettext('Remove'), itemId: 'removeBtn', iconCls: 'fa fa-trash-o', disabled: true, handler: 'onRemove' },
        { text: gettext('Resolve now'), itemId: 'runBtn', iconCls: 'fa fa-bolt', disabled: true, handler: 'onRun' },
        '->',
        { xtype: 'component', itemId: 'statusBar', html: '', style: 'padding-right: 10px; color: #888;' },
    ],

    dockedItems: [
        { xtype: 'component', dock: 'top', itemId: 'info', padding: '0 15 10 15', html: '' },
    ],

    listeners: { selectionchange: 'updateButtons' },

    controller: {
        xclass: 'Ext.app.ViewController',

        init: function() {
            this.canModify = PVE.homelab.hasCap('dc', 'Sys.Modify');
            this.load();
        },

        load: function() {
            var me = this;
            var view = me.getView();
            view.down('#statusBar').setHtml('<i class="fa fa-spinner fa-spin"></i> ' + Ext.htmlEncode(gettext('Loading...')));
            Proxmox.Utils.API2Request({
                url: PVE.homelab.api(view, 'dns-aliases'),
                method: 'GET',
                success: function(response) {
                    if (view.destroyed) { return; }
                    var d = response.result.data;
                    me.data = d;
                    PVE.homelab.gridFailed(view, false);
                    view.getStore().loadData(d.entries || []);
                    var html = PVE.homelab.hint(gettext('A firewall alias of the datacenter follows a DNS name, e.g. your dyndns name at home. The name is checked every 5 minutes. Use the alias as source or destination in any firewall rule (dc/name). Port forwards of this plugin do not use aliases.'), 'info');
                    if ((d.entries || []).length) {
                        html += PVE.homelab.hint(gettext('Whoever controls the DNS name decides which address your rules allow. Do not make such an alias your only way to the host.'), 'warn');
                        if (!d.timer_active) {
                            html += PVE.homelab.hint(gettext('The timer hotte-pve-tools-dns.timer is not running on this node.'), 'error');
                        }
                    }
                    if (!d.firewall_enabled) {
                        html += PVE.homelab.hint(gettext('The firewall is switched off (Datacenter - Firewall - Options): rules have no effect yet.'), 'warn');
                    }
                    view.down('#info').setHtml(html);
                    view.down('#statusBar').setHtml((d.entries || []).length
                        ? Ext.htmlEncode(gettext('for the whole cluster, resolved by node') + ' ' + d.node) : '');
                    view.updateLayout();
                    me.updateButtons();
                },
                failure: function(response) {
                    if (!view.destroyed) {
                        PVE.homelab.gridFailed(view, true);
                        view.down('#statusBar').setHtml('');
                        // above the table: long messages are cut off in the toolbar
                        view.down('#info').setHtml(PVE.homelab.hint(PVE.homelab.errText(response), 'error'));
                        view.updateLayout();
                    }
                },
            });
        },

        updateButtons: function() {
            var view = this.getView();
            var n = this.data ? (this.data.entries || []).length : 0;
            view.down('#addBtn').setDisabled(!this.canModify || !this.data || n >= this.data.max);
            view.down('#runBtn').setDisabled(!this.canModify || !n);
            view.down('#removeBtn').setDisabled(!this.canModify || !view.getSelection().length);
        },

        onRefresh: function() {
            this.load();
        },

        onRun: function() {
            var me = this;
            var view = me.getView();
            view.mask(gettext('Please wait...'));
            PVE.homelab.request({
                url: PVE.homelab.api(view, 'dns-alias-run'),
                params: { force: 1 },
                failure: function() { view.unmask(); },
                success: function(d) {
                    view.unmask();
                    Ext.toast(Ext.htmlEncode((d.changed || []).length ? d.changed.join(', ') : gettext('No address has changed.')));
                    me.load();
                },
            });
        },

        onAdd: function() {
            var me = this;
            var url = PVE.homelab.api(me.getView(), 'dns-alias');
            PVE.homelab.formWindow(gettext('Alias follows a DNS name'), 600, [
                {
                    xtype: 'textfield', name: 'host', fieldLabel: gettext('DNS name'), allowBlank: false, maxLength: 254,
                    emptyText: 'home.example.org', vtype: 'DnsName',
                },
                {
                    xtype: 'combobox', name: 'alias', fieldLabel: gettext('Alias'), allowBlank: false, queryMode: 'local',
                    editable: true, forceSelection: false, displayField: 'name', valueField: 'name', emptyText: 'home',
                    regex: /^[A-Za-z][A-Za-z0-9_-]{1,63}$/, regexText: gettext('Letters, digits, - and _, starting with a letter (at least 2 characters)'),
                    store: { fields: ['name', 'cidr'], data: me.data.other_aliases || [] },
                    listConfig: { getInnerTpl: function() { return '{name:htmlEncode} <span style="color: #888;">{cidr:htmlEncode}</span>'; } },
                },
                {
                    xtype: 'combobox', name: 'family', fieldLabel: gettext('Address type'), editable: false, value: 'ipv4',
                    store: [['ipv4', 'IPv4'], ['ipv6', 'IPv6']],
                },
                {
                    xtype: 'checkbox', name: 'private', inputValue: 1, fieldLabel: '&nbsp;', labelSeparator: '',
                    boxLabel: gettext('Accept private addresses (only for names of your own DNS server)'),
                },
                {
                    xtype: 'component',
                    html: PVE.homelab.hint(gettext('New name = a new alias is created. An alias from the list keeps its rules, its address is replaced. For IPv4 and IPv6 add two aliases.'), 'info'),
                },
            ], gettext('Preview'), function(values, win) {
                win.mask(gettext('Please wait...'));
                PVE.homelab.request({
                    url: url,
                    params: Ext.apply({ preview: 1 }, values),
                    failure: function() { win.unmask(); },
                    success: function(p) {
                        win.unmask();
                        var lines = [p.host + ' -> ' + p.addresses.join(', '),
                            gettext('Alias') + ' ' + p.alias + ': ' + (p.exists ? p.old + ' -> ' : gettext('new') + ', ') + p.ip];
                        (p.refs || []).forEach(function(r) { lines.push(gettext('used in') + ' ' + r.file + ' (' + r.count + ')'); });
                        PVE.homelab.previewWindow({
                            title: gettext('Preview'),
                            lines: lines,
                            warning: p.addresses.length > 1
                                ? gettext('The name has several addresses, an alias holds only one. Traffic from the other addresses does not match.')
                                : gettext('From now on the owner of this DNS name decides which address the rules with this alias match.'),
                            forceLabel: p.exists ? gettext('Replace the address of the existing alias. Its rules change at once.') : undefined,
                            onApply: function(w) {
                                PVE.homelab.request({
                                    url: url, win: w, params: Ext.apply(p.exists ? { adopt: 1 } : {}, values),
                                    success: function() {
                                        win.close();
                                        me.load();
                                    },
                                });
                            },
                        });
                    },
                });
            });
        },

        onRemove: function() {
            var me = this;
            var view = me.getView();
            var sel = view.getSelection();
            if (!sel.length) { return; }
            var e = sel[0].data;
            var used = (e.refs || []).length;
            PVE.homelab.previewWindow({
                title: gettext('Remove'),
                width: 550,
                lines: [e.alias + '  (' + e.host + ')'],
                warning: used ? gettext('The alias stays with its last address because rules use it. It is not updated any more.')
                    : gettext('The alias is not updated any more. Without the check mark it stays with its last address.'),
                applyText: gettext('Remove'),
                onApply: function(w) {
                    var also = w.down('#alsoAlias');
                    PVE.homelab.request({
                        url: PVE.homelab.api(view, 'dns-alias') + '?' + Ext.Object.toQueryString(
                            Ext.apply({ alias: e.alias }, also && also.getValue() ? { 'remove-alias': 1 } : {})),
                        method: 'DELETE', win: w,
                        success: function() { me.load(); },
                    });
                },
            }).add(used || !e.exists ? [] : [{
                xtype: 'checkbox', itemId: 'alsoAlias', margin: '10 0 0 0', boxLabel: gettext('Also delete the alias from the firewall'),
            }]);
        },
    },
});

Ext.define('PVE.homelab.DnsAliasesTab', {
    override: 'PVE.node.Config',

    initComponent: function() {
        var me = this;
        me.callParent();

        PVE.homelab.addNodeTab(me, {
            xtype: 'pveHomelabDnsAliases',
            title: gettext('DNS Aliases'),
            iconCls: 'fa fa-globe',
            itemId: 'homelab-dns',
            requiredCaps: ['dc', 'Sys.Audit'],
        });
    },
});
