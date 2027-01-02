#!/bin/bash
# ============================================================
# Hotte Lab Tools for Proxmox VE - installer
# Installs HomeLab Tools plugin for Proxmox VE 9.x
# (verified against pve-manager 9.3.1)
# ============================================================

set -euo pipefail

PLUGIN_NAME="pve-homelab-tools"   # internal id (markers/backups), keep for compatibility
DISPLAY_NAME="Hotte Lab Tools for Proxmox VE"
PLUGIN_VERSION="0.14.0"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Paths
PVE_MANAGER_DIR="/usr/share/pve-manager"
PVE_API_DIR="/usr/share/perl5/PVE/API2"
INDEX_TPL="${PVE_MANAGER_DIR}/index.html.tpl"
NODES_PM="${PVE_API_DIR}/Nodes.pm"
PLUGIN_JS_DIR="${PVE_MANAGER_DIR}/js/homelab"
NOTIFY_TPL_DIR="${PVE_MANAGER_DIR}/templates/default"
# NONINTERACTIVE=1 (set by the .deb maintainer scripts): never prompt
NONINTERACTIVE="${NONINTERACTIVE:-0}"
BACKUP_SUFFIX=".distrib-${PLUGIN_NAME}"

MARK_BEGIN="BEGIN ${PLUGIN_NAME}"
MARK_END="END ${PLUGIN_NAME}"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color
# No colors outside of a real terminal: the PVE task viewer shows the codes as text. TERM matters too, because apt
# gives dpkg a pseudo terminal even when its own output goes to a log (then TERM is unset, bash makes it 'dumb').
if [[ ! -t 1 || "${TERM:-dumb}" == dumb || -n "${NO_COLOR:-}" ]]; then
    RED='' GREEN='' YELLOW='' BLUE='' NC=''
fi

log_info()  { echo -e "${BLUE}[INFO]${NC}  $1"; }
log_ok()    { echo -e "${GREEN}[OK]${NC}    $1"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $1"; }
log_error() { echo -e "${RED}[ERROR]${NC} $1"; }

# Remove everything between our BEGIN/END markers (inclusive) from a file.
strip_block() {
    local file="$1"
    sed -i "/${MARK_BEGIN}/,/${MARK_END}/d" "$file"
}

# ============================================================
# Pre-flight checks
# ============================================================
preflight() {
    log_info "Running pre-flight checks..."

    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root."
        exit 1
    fi

    if ! command -v pveversion &>/dev/null; then
        log_error "pveversion not found. Is this a Proxmox VE system?"
        exit 1
    fi

    local pve_ver
    pve_ver=$(pveversion | grep -oP 'pve-manager/\K[0-9]+\.[0-9]+(\.[0-9]+)?' || true)
    local pve_major="${pve_ver%%.*}"

    if [[ -z "$pve_ver" ]]; then
        log_error "Could not determine the pve-manager version."
        exit 1
    elif [[ "$pve_major" -ne 9 ]]; then
        log_warn "PVE version $pve_ver detected. This plugin is built for PVE 9.x."
        if [[ "$NONINTERACTIVE" == 1 ]]; then
            log_error "Refusing to install on PVE $pve_ver without confirmation."
            exit 1
        fi
        read -rp "Continue anyway? [y/N] " response
        [[ "$response" =~ ^[yY]$ ]] || exit 0
    else
        log_ok "PVE version $pve_ver detected."
    fi

    for f in "$INDEX_TPL" "$NODES_PM"; do
        if [[ ! -f "$f" ]]; then
            log_error "$f not found."
            exit 1
        fi
    done

    # Nodes.pm layout check: our subclass goes into PVE::API2::Nodes::Nodeinfo,
    # which ends where 'package PVE::API2::Nodes;' starts.
    if ! grep -q '^package PVE::API2::Nodes::Nodeinfo;' "$NODES_PM" \
        || ! grep -q '^package PVE::API2::Nodes;' "$NODES_PM"; then
        log_error "Unexpected layout of $NODES_PM - refusing to patch."
        exit 1
    fi

    # The API module must compile against this host's PVE libraries.
    if ! perl -I"${SCRIPT_DIR}" -c "${SCRIPT_DIR}/PVE/API2/HomelabTools.pm" >/dev/null 2>&1; then
        log_error "HomelabTools.pm does not compile on this host:"
        perl -I"${SCRIPT_DIR}" -c "${SCRIPT_DIR}/PVE/API2/HomelabTools.pm" || true
        exit 1
    fi

    log_ok "Pre-flight checks passed."
}

# ============================================================
# Backup original files (only while they are unpatched, so a
# backup always matches the currently installed pve-manager)
# ============================================================
backup_originals() {
    log_info "Backing up original files..."
    for f in "$INDEX_TPL" "$NODES_PM"; do
        if ! grep -q "$MARK_BEGIN" "$f"; then
            cp -a "$f" "${f}${BACKUP_SUFFIX}"
            log_ok "Backed up $(basename "$f")"
        else
            log_info "$(basename "$f") is already patched, keeping existing backup."
        fi
    done
}

# ============================================================
# Install Perl API module
# ============================================================
install_api() {
    log_info "Installing API module..."
    command install -m 0644 "${SCRIPT_DIR}/PVE/API2/HomelabTools.pm" "${PVE_API_DIR}/HomelabTools.pm"
    log_ok "Installed HomelabTools.pm"
}

# ============================================================
# Install JavaScript GUI files
# ============================================================
install_gui() {
    log_info "Installing GUI files..."

    rm -rf "$PLUGIN_JS_DIR"
    mkdir -p "$PLUGIN_JS_DIR"

    for js_file in "${SCRIPT_DIR}"/www/*.js; do
        [[ -f "$js_file" ]] || continue
        command install -m 0644 "$js_file" "${PLUGIN_JS_DIR}/$(basename "$js_file")"
        log_ok "Installed $(basename "$js_file")"
    done

    # user manual + test status, shown in the GUI (GET plugin-docs); the .deb keeps them in docs/
    mkdir -p "${PLUGIN_JS_DIR}/docs"
    local doc
    for doc in docs/MANUAL.md docs/HANDBUCH.md docs/TESTING-STATUS.md TESTING-STATUS.md; do
        [[ -f "${SCRIPT_DIR}/${doc}" ]] || continue
        command install -m 0644 "${SCRIPT_DIR}/${doc}" "${PLUGIN_JS_DIR}/docs/$(basename "$doc")"
    done
}

# ============================================================
# Notification templates (host backup), used by PVE::Notify
# ============================================================
install_templates() {
    [[ -d "${SCRIPT_DIR}/templates" && -d "$NOTIFY_TPL_DIR" ]] || return 0
    for t in "${SCRIPT_DIR}"/templates/homelab-*.hbs; do
        [[ -f "$t" ]] || continue
        command install -m 0644 "$t" "${NOTIFY_TPL_DIR}/$(basename "$t")"
    done
    log_ok "Installed notification templates"
}

# ============================================================
# Patch index.html.tpl to load our JS files (after pvemanagerlib.js)
# ============================================================
patch_index() {
    log_info "Patching index.html.tpl..."

    # Always rebuild the block, so added/removed modules are picked up.
    strip_block "$INDEX_TPL"

    local ver
    ver="${PLUGIN_VERSION}-$(date +%s)"
    local block_file
    block_file=$(mktemp)
    {
        echo "    <!-- ${MARK_BEGIN} v${PLUGIN_VERSION} -->"
        # LC_ALL=C: deterministic order, 00-HomelabCommon.js first
        for js_file in $(cd "$PLUGIN_JS_DIR" && LC_ALL=C ls -1 -- *.js); do
            echo "    <script type=\"text/javascript\" src=\"/pve2/js/homelab/${js_file}?ver=${ver}\"></script>"
        done
        echo "    <!-- ${MARK_END} -->"
    } > "$block_file"

    if ! grep -q '</head>' "$INDEX_TPL"; then
        rm -f "$block_file"
        log_error "No </head> in index.html.tpl - cannot patch."
        exit 1
    fi
    # insert the block right before </head>, i.e. after pvemanagerlib.js
    BLOCK="$(cat "$block_file")" perl -0pi -e 's{^(\s*</head>)}{$ENV{BLOCK}\n$1}m' "$INDEX_TPL"
    rm -f "$block_file"

    if ! grep -q "$MARK_BEGIN" "$INDEX_TPL"; then
        log_error "Patching index.html.tpl failed."
        exit 1
    fi
    log_ok "Patched index.html.tpl"
}

# ============================================================
# Register API endpoint in PVE's node API
# (PVE::API2::Nodes::Nodeinfo => /nodes/{node}/homelab-tools)
# ============================================================
patch_nodes_api() {
    log_info "Registering API endpoint..."

    strip_block "$NODES_PM"

    local block
    block="# -- ${MARK_BEGIN} --
use PVE::API2::HomelabTools;

__PACKAGE__->register_method({
    subclass => \"PVE::API2::HomelabTools\",
    path => 'homelab-tools',
});
# -- ${MARK_END} --
"
    # Insert right before 'package PVE::API2::Nodes;', i.e. at the end of
    # the Nodeinfo package (and not into PVE::API2::Nodes = /nodes).
    BLOCK="$block" perl -0pi -e 's/^(package PVE::API2::Nodes;\n)/$ENV{BLOCK}$1/m' "$NODES_PM"

    if ! grep -q "$MARK_BEGIN" "$NODES_PM"; then
        log_error "Patching Nodes.pm failed."
        exit 1
    fi

    # Verify that the patched API still loads - otherwise roll back,
    # a broken Nodes.pm takes down pvedaemon/pveproxy.
    if ! perl -e 'use PVE::API2::Nodes; exit(PVE::API2::Nodes::Nodeinfo->find_handler("GET", "homelab-tools") ? 0 : 1);' >/dev/null 2>&1; then
        log_error "Patched Nodes.pm does not load - restoring original:"
        perl -e 'use PVE::API2::Nodes;' || true
        strip_block "$NODES_PM"
        exit 1
    fi

    log_ok "Registered /nodes/{node}/homelab-tools"
}

# ============================================================
# Re-enable the host backup timer after a reinstall (uninstall
# disables it because it calls the plugin API)
# ============================================================
HB_TIMER="pve-homelab-host-backup.timer"
restore_timers() {
    local node cfg
    node="$(hostname -s)"
    cfg="/etc/pve/homelab-tools/host-backup/${node}.json"
    if [[ -f "/etc/systemd/system/${HB_TIMER}" && -f "$cfg" ]] \
        && perl -MJSON -e 'exit(decode_json(do { local $/; <STDIN> })->{schedule_enabled} ? 0 : 1)' < "$cfg" 2>/dev/null; then
        systemctl daemon-reload
        systemctl enable --now "$HB_TIMER" >/dev/null 2>&1 && log_ok "Host backup timer enabled." \
            || log_warn "Could not enable ${HB_TIMER}."
    fi
}

# ============================================================
# Daily update check (and anonymous usage count, if switched on)
# in the background. The API decides whether GitHub is contacted
# (settings auto_check / usage_ping in update-channel.json).
# ============================================================
UC_UNIT="hotte-pve-tools-update-check"
install_update_timer() {
    cat > "/etc/systemd/system/${UC_UNIT}.service" <<'UNIT'
[Unit]
Description=Hotte Lab Tools: daily update check (switch off on the overview page)
After=pvedaemon.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/pvesh get /nodes/localhost/homelab-tools/plugin-update --background 1 --output-format json
StandardOutput=null
UNIT
    cat > "/etc/systemd/system/${UC_UNIT}.timer" <<'UNIT'
[Unit]
Description=Hotte Lab Tools: daily update check

[Timer]
OnCalendar=daily
RandomizedDelaySec=6h
Persistent=true

[Install]
WantedBy=timers.target
UNIT
    systemctl daemon-reload
    systemctl enable --now "${UC_UNIT}.timer" >/dev/null 2>&1 && log_ok "Daily update check timer enabled." \
        || log_warn "Could not enable ${UC_UNIT}.timer."
}
# Firewall aliases that follow a DNS name: every 5 minutes, idle (condition) while there are none
DNS_UNIT="hotte-pve-tools-dns"
install_dns_timer() {
    cat > "/etc/systemd/system/${DNS_UNIT}.service" <<'UNIT'
[Unit]
Description=Hotte Lab Tools: update firewall aliases that follow a DNS name
After=pve-cluster.service network-online.target
Wants=network-online.target
ConditionPathExists=/etc/pve/homelab-tools/dns-aliases.json

[Service]
Type=oneshot
ExecStart=/usr/bin/pvesh create /nodes/localhost/homelab-tools/dns-alias-run --output-format json
StandardOutput=null
UNIT
    cat > "/etc/systemd/system/${DNS_UNIT}.timer" <<'UNIT'
[Unit]
Description=Hotte Lab Tools: firewall aliases that follow a DNS name

[Timer]
OnCalendar=*:0/5
RandomizedDelaySec=30

[Install]
WantedBy=timers.target
UNIT
    systemctl daemon-reload
    systemctl enable --now "${DNS_UNIT}.timer" >/dev/null 2>&1 && log_ok "DNS alias timer enabled (idle until used)." \
        || log_warn "Could not enable ${DNS_UNIT}.timer."
}
remove_dns_timer() {
    systemctl disable --now "${DNS_UNIT}.timer" >/dev/null 2>&1 || true
    rm -f "/etc/systemd/system/${DNS_UNIT}.service" "/etc/systemd/system/${DNS_UNIT}.timer"
    systemctl daemon-reload
}
remove_update_timer() {
    systemctl disable --now "${UC_UNIT}.timer" >/dev/null 2>&1 || true
    rm -f "/etc/systemd/system/${UC_UNIT}.service" "/etc/systemd/system/${UC_UNIT}.timer"
    systemctl daemon-reload
}

# ============================================================
# Pending automatic rollbacks (safe apply): transient systemd
# timers pve-homelab-rollback-<id>-<expires>.timer that run
# /var/lib/pve-homelab-tools/rollback/<id>/revert.sh
# ============================================================
ROLLBACK_DIR="/var/lib/pve-homelab-tools/rollback"
rollback_timers() {
    systemctl list-units --all --plain --no-legend 'pve-homelab-rollback-*.timer' 2>/dev/null | awk '{print $1}' || true
}
cancel_rollbacks() {
    local u
    for u in $(rollback_timers); do
        systemctl stop "$u" >/dev/null 2>&1 || true
        log_warn "Pending automatic rollback cancelled: ${u} (the change stays applied)."
    done
    # revert.sh exits without a snapshot directory, so a timer that could not be stopped does nothing
    rm -rf "$ROLLBACK_DIR"
}

# ============================================================
# Restart services to apply changes
# ============================================================
restart_services() {
    # The GUI update task (POST plugin-update) restarts the services itself after it has finished,
    # otherwise the restart kills the task and it ends with 'received interrupt'.
    if [[ "${HOTTE_DEFER_RESTART:-0}" == 1 ]]; then
        log_info "Restart of pvedaemon and pveproxy is left to the update task."
        return 0
    fi
    log_info "In the web shell of PVE the connection ends now - that is expected, the installation still finishes."
    log_info "Wait a moment, then reload the web UI with Ctrl+Shift+R."
    log_info "Restarting pvedaemon and pveproxy..."
    systemctl restart pvedaemon.service pveproxy.service
    log_ok "Services restarted."
    log_info "Reload the web UI with Ctrl+Shift+R."
}

# ============================================================
# Main install flow
# ============================================================
do_install() {
    echo ""
    echo "======================================"
    echo "  ${DISPLAY_NAME} v${PLUGIN_VERSION}"
    echo "  HomeLab Tools for Proxmox VE"
    echo "======================================"
    echo ""

    preflight
    backup_originals
    install_api
    install_gui
    install_templates
    patch_index
    patch_nodes_api
    restart_services
    restore_timers
    install_update_timer
    install_dns_timer

    echo ""
    log_ok "Installation complete!"
    log_info "Open the PVE web UI and select a node: new menu entry 'Hotte Lab Tools' with all tools."
    log_info "In a cluster: install on every node."
    # during postinst dpkg still reports "half-configured": DPKG_MAINTSCRIPT_PACKAGE tells us we run from the package
    if [ "${DPKG_MAINTSCRIPT_PACKAGE:-}" = "hotte-pve-tools" ] \
        || dpkg-query -W -f='${Status}' hotte-pve-tools 2>/dev/null | grep -q 'ok installed'; then
        log_info "Installed as package: pve-manager updates are re-patched automatically."
    else
        log_warn "pve-manager updates overwrite the patches - run this installer again afterwards"
        log_warn "(or install the .deb package, which does that automatically)."
    fi
    echo ""
}

# ============================================================
# Uninstall: remove only our marked blocks (restoring an old
# backup could downgrade files after a pve-manager update)
# ============================================================
do_uninstall() {
    echo ""
    log_info "Uninstalling ${DISPLAY_NAME}..."

    if [[ $EUID -ne 0 ]]; then
        log_error "This script must be run as root."
        exit 1
    fi

    for f in "$INDEX_TPL" "$NODES_PM"; do
        if [[ -f "$f" ]] && grep -q "$MARK_BEGIN" "$f"; then
            strip_block "$f"
            log_ok "Removed patch from $(basename "$f")"
        fi
        rm -f "${f}${BACKUP_SUFFIX}"
    done

    rm -f "${PVE_API_DIR}/HomelabTools.pm"
    rm -rf "$PLUGIN_JS_DIR"
    rm -f "${NOTIFY_TPL_DIR}"/homelab-host-backup-*.hbs
    log_ok "Plugin files removed."

    # The host backup timer calls the plugin API -> disable it (re-enabled by install).
    if systemctl is-enabled -q "$HB_TIMER" 2>/dev/null; then
        systemctl disable --now "$HB_TIMER" >/dev/null 2>&1 || true
        log_ok "Host backup timer disabled (re-enabled by a new install)."
    fi
    if systemctl is-enabled -q pve-homelab-nat.service 2>/dev/null; then
        log_warn "Port forwarding rules stay active (pve-homelab-nat.service does not need the plugin)."
        log_warn "To remove them: systemctl disable --now pve-homelab-nat.service"
    fi
    cancel_rollbacks
    remove_update_timer
    log_ok "Daily update check timer removed."
    remove_dns_timer
    [[ -f /etc/pve/homelab-tools/dns-aliases.json ]] \
        && log_warn "Firewall aliases no longer follow their DNS names; they keep the last address."
    log_info "Data in /etc/pve/homelab-tools/ and firewall rules were kept."

    systemctl restart pvedaemon.service pveproxy.service
    log_ok "Services restarted."

    echo ""
    log_ok "Uninstall complete!"
    echo ""
}

# ============================================================
# Re-apply the patches after pve-manager replaced index.html.tpl
# or Nodes.pm (dpkg trigger of the .deb package). Files of the
# plugin itself are still in place, only the two patches are redone.
# ============================================================
do_repatch() {
    NONINTERACTIVE=1
    log_info "Re-applying ${DISPLAY_NAME} patches after a pve-manager update..."
    preflight
    backup_originals
    install_api
    install_gui
    install_templates
    patch_index
    patch_nodes_api
    restart_services
}

# ============================================================
# Status
# ============================================================
do_status() {
    local ok=1
    grep -q "$MARK_BEGIN" "$INDEX_TPL" && log_ok "index.html.tpl patched" || { log_warn "index.html.tpl NOT patched"; ok=0; }
    grep -q "$MARK_BEGIN" "$NODES_PM" && log_ok "Nodes.pm patched" || { log_warn "Nodes.pm NOT patched"; ok=0; }
    [[ -f "${PVE_API_DIR}/HomelabTools.pm" ]] && log_ok "HomelabTools.pm installed" || { log_warn "HomelabTools.pm missing"; ok=0; }
    [[ -d "$PLUGIN_JS_DIR" ]] && log_ok "GUI files installed" || { log_warn "GUI files missing"; ok=0; }
    local u
    for u in $(rollback_timers); do
        log_warn "Change waiting for confirmation (automatic rollback): ${u}"
    done
    [[ $ok -eq 1 ]] || log_info "Run '$0 install' to (re)apply."
}

# ============================================================
# CLI
# ============================================================
case "${1:-install}" in
    install|--install)
        do_install
        ;;
    uninstall|remove|--uninstall)
        do_uninstall
        ;;
    status|--status)
        do_status
        ;;
    repatch)
        do_repatch
        ;;
    *)
        echo "Usage: $0 {install|uninstall|status|repatch}"
        exit 1
        ;;
esac
