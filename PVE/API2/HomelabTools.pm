package PVE::API2::HomelabTools;

use strict;
use warnings;

use PVE::RESTHandler;
use PVE::JSONSchema qw(get_standard_option);
use PVE::Storage;
use PVE::Tools qw(run_command file_get_contents);
use PVE::RPCEnvironment;
use PVE::INotify;
use PVE::Cluster;
use PVE::ProcFSTools;
use POSIX qw(strftime);
use JSON;

use base qw(PVE::RESTHandler);

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools
# ============================================================
__PACKAGE__->register_method({
    name      => 'index',
    path      => '',
    method    => 'GET',
    description => 'HomeLab Tools API index.',
    permissions => { user => 'all' },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => {
        type  => 'array',
        items => {
            type       => 'object',
            properties => {
                subdir => { type => 'string' },
            },
        },
    },
    code => sub {
        return [
            { subdir => 'storage-status' },
            { subdir => 'storage-reconnect' },
            { subdir => 'backup-status' },
            { subdir => 'backup-kill' },
            { subdir => 'single-node-status' },
            { subdir => 'single-node-apply' },
            { subdir => 'firewall-overview' },
            { subdir => 'firewall-preset' },
            { subdir => 'proxy-status' },
            { subdir => 'proxy-config' },
            { subdir => 'proxy-routes' },
            { subdir => 'proxy-access-lists' },
            { subdir => 'proxy-route' },
            { subdir => 'proxy-create-lxc' },
        ];
    },
});

# ################################################################
# MODULE: Storage Reconnect
# ################################################################

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/storage-status
# ============================================================
__PACKAGE__->register_method({
    name      => 'storage_status',
    path      => 'storage-status',
    method    => 'GET',
    description => 'Get mount status of all network-based storages (SMB/CIFS, NFS).',
    permissions => {
        check => ['perm', '/storage', ['Datastore.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => {
        type  => 'array',
        items => {
            type       => 'object',
            properties => {
                storage    => { type => 'string', description => 'Storage ID' },
                type       => { type => 'string', description => 'Storage type (nfs, cifs)' },
                server     => { type => 'string', description => 'Remote server address' },
                share      => { type => 'string', optional => 1, description => 'Remote share/export path' },
                mountpoint => { type => 'string', description => 'Local mount point' },
                mounted    => { type => 'boolean', description => 'Currently mounted' },
                stale      => { type => 'boolean', description => 'Mount appears stale/hung' },
                enabled    => { type => 'boolean', description => 'Enabled in config' },
            },
        },
    },
    code => sub {
        my ($param) = @_;

        my $cfg = PVE::Storage::config();
        my $result = [];

        foreach my $sid (sort keys %{$cfg->{ids}}) {
            my $scfg = $cfg->{ids}->{$sid};
            my $type = $scfg->{type};
            next unless $type =~ /^(nfs|cifs)$/;

            my $mountpoint = PVE::Storage::storage_path($cfg, $sid);
            my $server     = $scfg->{server}  // '';
            my $share      = $scfg->{share}   // $scfg->{export} // '';
            my $enabled    = !$scfg->{disable};
            my $mounted    = _is_mounted($mountpoint);
            my $stale      = $mounted ? _is_stale($mountpoint) : 0;

            push @$result, {
                storage    => $sid,
                type       => $type,
                server     => $server,
                share      => $share,
                mountpoint => $mountpoint,
                mounted    => $mounted ? 1 : 0,
                stale      => $stale ? 1 : 0,
                enabled    => $enabled ? 1 : 0,
            };
        }

        return $result;
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/storage-reconnect
# ============================================================
__PACKAGE__->register_method({
    name      => 'storage_reconnect',
    path      => 'storage-reconnect',
    method    => 'POST',
    description => 'Reconnect (unmount + remount) a network storage.',
    protected  => 1,
    permissions => {
        check => ['perm', '/storage', ['Datastore.Allocate']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            storage => {
                type        => 'string',
                description => 'Storage ID to reconnect.',
            },
            force => {
                type        => 'boolean',
                optional    => 1,
                default     => 0,
                description => 'Force reconnect even if storage appears in use.',
            },
        },
    },
    returns => {
        type       => 'object',
        properties => {
            success => { type => 'boolean' },
            message => { type => 'string' },
        },
    },
    code => sub {
        my ($param) = @_;

        my $sid   = $param->{storage};
        my $force = $param->{force} // 0;

        my $cfg  = PVE::Storage::config();
        my $scfg = $cfg->{ids}->{$sid};

        die "Storage '$sid' not found.\n" if !$scfg;
        die "Storage '$sid' is not a network mount type (nfs/cifs).\n"
            unless $scfg->{type} =~ /^(nfs|cifs)$/;

        my $mountpoint = PVE::Storage::storage_path($cfg, $sid);

        if (!$force && _storage_has_active_backups($sid)) {
            return {
                success => 0,
                message => "Storage '$sid' has active backups. Use 'force' to override.",
            };
        }

        # Lazy unmount (handles stale mounts)
        eval { run_command(['umount', '-l', $mountpoint], timeout => 15); };
        sleep(1);

        # Re-activate through PVE's own mechanism
        eval { PVE::Storage::activate_storage($cfg, $sid); };
        if ($@) {
            return { success => 0, message => "Reconnect failed: $@" };
        }

        if (_is_mounted($mountpoint) && !_is_stale($mountpoint)) {
            return { success => 1, message => "Storage '$sid' successfully reconnected." };
        } else {
            return {
                success => 0,
                message => "Storage '$sid' mount verification failed. Check server connectivity.",
            };
        }
    },
});

# ################################################################
# MODULE: Backup Force Stop
# ################################################################

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/backup-status
# Returns list of running/stuck backup tasks and orphan locks
# ============================================================
__PACKAGE__->register_method({
    name      => 'backup_status',
    path      => 'backup-status',
    method    => 'GET',
    description => 'List running/stuck vzdump backup tasks and orphan backup lock files.',
    permissions => {
        check => ['perm', '/', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => {
        type  => 'array',
        items => {
            type       => 'object',
            properties => {
                vmid      => { type => 'integer', optional => 1, description => 'Guest VMID' },
                vmname    => { type => 'string',  optional => 1, description => 'Guest name' },
                vmtype    => { type => 'string',  optional => 1, description => 'qemu or lxc' },
                upid      => { type => 'string',  optional => 1, description => 'PVE task UPID' },
                pid       => { type => 'integer', optional => 1, description => 'Process ID' },
                starttime => { type => 'integer', optional => 1, description => 'Task start time (epoch)' },
                status    => { type => 'string',  description => 'running, stuck, or orphan-lock' },
                lockfile  => { type => 'string',  optional => 1, description => 'Path to lock file' },
            },
        },
    },
    code => sub {
        my ($param) = @_;

        my $node = $param->{node};
        my $result = [];
        my $seen_vmids = {};

        # Step 1: running vzdump tasks from the PVE task list
        my $tasks = _get_active_vzdump_tasks($node);

        foreach my $task (@$tasks) {
            my $vmid = $task->{vmid};
            $seen_vmids->{$vmid} = 1 if $vmid;

            my $status = 'running';
            $status = 'stuck' if $task->{starttime} && (time() - $task->{starttime}) > 3600;
            $status = 'stuck' if !$task->{alive};

            my ($vmname, $vmtype) = $vmid ? _get_guest_info($vmid) : ('', '');
            my $lock = $vmid ? _guest_lock($vmid) : undef;

            push @$result, {
                vmid      => $vmid,
                vmname    => $vmname,
                vmtype    => $vmtype,
                upid      => $task->{upid},
                pid       => $task->{pid},
                starttime => $task->{starttime},
                status    => $status,
                lockfile  => $lock ? "config lock: $lock" : '',
            };
        }

        # Step 2: guests left with "lock: backup" while no backup is running at all.
        # (A multi-guest job has no VMID in its UPID, so with any vzdump task
        # running we cannot tell which lock is stale and report none.)
        my $any_running = grep { $_->{alive} } @$tasks;
        if (!$any_running) {
            foreach my $vmid (_find_backup_locked_guests()) {
                next if $seen_vmids->{$vmid};
                my ($vmname, $vmtype) = _get_guest_info($vmid);
                push @$result, {
                    vmid     => $vmid,
                    vmname   => $vmname,
                    vmtype   => $vmtype,
                    status   => 'orphan-lock',
                    lockfile => 'config lock: backup',
                };
            }
        }

        return $result;
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/backup-kill
# Kill a backup task and/or clean up lock files
# ============================================================
__PACKAGE__->register_method({
    name      => 'backup_kill',
    path      => 'backup-kill',
    method    => 'POST',
    description => 'Stop or force-kill a vzdump backup task and optionally clean lock files.',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            action => {
                type        => 'string',
                description => 'Action: stop (SIGTERM), kill (SIGKILL+cleanup), clean-locks (remove locks only).',
                enum        => ['stop', 'kill', 'clean-locks'],
            },
            upid => {
                type        => 'string',
                optional    => 1,
                description => 'UPID of the task to stop.',
            },
            vmid => {
                type        => 'integer',
                optional    => 1,
                description => 'VMID to target.',
            },
            force => {
                type        => 'boolean',
                optional    => 1,
                default     => 0,
                description => 'Force operation without safety checks.',
            },
        },
    },
    returns => {
        type       => 'object',
        properties => {
            success       => { type => 'boolean' },
            message       => { type => 'string' },
            killed_pids   => { type => 'string', optional => 1 },
            cleaned_locks => { type => 'string', optional => 1 },
        },
    },
    code => sub {
        my ($param) = @_;

        my $action = $param->{action};
        my $upid   = $param->{upid};
        my $vmid   = $param->{vmid};
        my $force  = $param->{force} // 0;

        die "Either 'upid' or 'vmid' must be specified.\n"
            if !$upid && !$vmid;

        my $task;
        if ($upid) {
            $task = PVE::Tools::upid_decode($upid, 1);
            die "Invalid UPID.\n" if !$task;
            die "UPID is not a vzdump task.\n" if $task->{type} ne 'vzdump';
            die "UPID belongs to node '$task->{node}'.\n" if $task->{node} ne $param->{node};
            $vmid //= $task->{id} if $task->{id} && $task->{id} =~ /^\d+$/;
        }

        # PIDs to act on: the task's worker process (verified via its start time),
        # otherwise vzdump processes for exactly this VMID. Never "all vzdump".
        my @pids;
        if ($task) {
            push @pids, $task->{pid}
                if PVE::ProcFSTools::check_process_running($task->{pid}, $task->{pstart});
        } elsif ($vmid) {
            @pids = _find_vzdump_pids($vmid);
        }

        my @killed_pids;
        my @cleaned_locks;

        # ---- Action: stop (graceful SIGTERM, like "Stop" in the task viewer) ----
        if ($action eq 'stop') {
            return {
                success => 0,
                message => "No running process found. Try 'Clean Locks' if a lock remains.",
            } if !@pids;

            kill('TERM', @pids);
            for (1 .. 10) {
                last if !grep { _pid_alive($_) } @pids;
                sleep(1);
            }
            my @alive = grep { _pid_alive($_) } @pids;
            return {
                success => 0,
                message => "Process(es) " . join(', ', @alive) . " did not stop after SIGTERM. Try 'Force Kill'.",
            } if @alive;
            push @killed_pids, @pids;
        }

        # ---- Action: kill (SIGKILL + cleanup) ----
        if ($action eq 'kill') {
            foreach my $pid (@pids) {
                next if !_pid_alive($pid);
                # children first (tar, zstd, ...)
                foreach my $cpid (reverse _get_child_pids($pid)) {
                    if (_pid_alive($cpid)) {
                        kill('KILL', $cpid);
                        push @killed_pids, $cpid;
                    }
                }
                kill('KILL', $pid);
                push @killed_pids, $pid;
            }

            if ($vmid) {
                _qemu_cancel_backup($vmid);
                _cleanup_vzdump_tmp($vmid);
                push @cleaned_locks, "$vmid (lock: backup)" if eval { _unlock_guest_backup($vmid) };
            }
        }

        # ---- Action: clean-locks ----
        if ($action eq 'clean-locks') {
            die "VMID required for clean-locks.\n" if !$vmid;
            my @running = grep { $_->{alive} } @{_get_active_vzdump_tasks($param->{node})};
            die "A backup task is still running on this node. Stop it first or use 'force'.\n"
                if @running && !$force;
            push @cleaned_locks, "$vmid (lock: backup)" if _unlock_guest_backup($vmid);
        }

        my @msg_parts;
        push @msg_parts, "Killed PIDs: " . join(', ', @killed_pids) if @killed_pids;
        push @msg_parts, "Removed locks: " . join(', ', @cleaned_locks) if @cleaned_locks;

        my $message = @msg_parts
            ? join('. ', @msg_parts) . '.'
            : 'No processes killed and no locks found to clean.';

        return {
            success       => (@killed_pids || @cleaned_locks) ? 1 : 0,
            message       => $message,
            killed_pids   => join(',', @killed_pids),
            cleaned_locks => join(',', @cleaned_locks),
        };
    },
});

# ################################################################
# MODULE: Single Node Mode
# ################################################################

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/single-node-status
# ============================================================
__PACKAGE__->register_method({
    name      => 'single_node_status',
    path      => 'single-node-status',
    method    => 'GET',
    description => 'Get single-node/cluster status and service recommendations.',
    permissions => {
        check => ['perm', '/', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => {
        type       => 'object',
        properties => {
            hostname       => { type => 'string' },
            node_count     => { type => 'integer' },
            quorate        => { type => 'boolean' },
            expected_votes => { type => 'integer', optional => 1 },
            total_votes    => { type => 'integer', optional => 1 },
            services       => {
                type  => 'array',
                items => {
                    type       => 'object',
                    properties => {
                        name                => { type => 'string' },
                        active              => { type => 'boolean' },
                        enabled             => { type => 'boolean' },
                        recommendation      => { type => 'string' },
                        recommendation_text => { type => 'string' },
                    },
                },
            },
        },
    },
    code => sub {
        my ($param) = @_;

        my $node = $param->{node};
        my $hostname = '';
        eval { $hostname = PVE::INotify::nodename(); };
        $hostname ||= $node;

        # Detect cluster status
        my $node_count = 1;
        my $quorate = 1;
        my $expected_votes = 0;
        my $total_votes = 0;
        my $is_clustered = -f '/etc/corosync/corosync.conf';

        if ($is_clustered) {
            eval {
                my $status_output = '';
                run_command(['pvecm', 'status'], outfunc => sub { $status_output .= "$_[0]\n"; }, timeout => 10);

                if ($status_output =~ /Nodes:\s*(\d+)/) {
                    $node_count = int($1);
                }
                if ($status_output =~ /Quorate:\s*(Yes|No)/i) {
                    $quorate = lc($1) eq 'yes' ? 1 : 0;
                }
                if ($status_output =~ /Expected votes:\s*(\d+)/) {
                    $expected_votes = int($1);
                }
                if ($status_output =~ /Total votes:\s*(\d+)/) {
                    $total_votes = int($1);
                }
            };
            # If pvecm fails, we're likely single-node or corosync not running
            if ($@) {
                $node_count = 1;
                $quorate = 1;
            }
        }

        my $is_single = ($node_count <= 1);

        # Check service status
        my @services;
        my @svc_list = (
            {
                name => 'corosync',
                single_rec => 'ok',
                single_text => 'Not running without cluster config (no action needed)',
                cluster_rec => 'keep',
                cluster_text => 'Required for cluster communication',
            },
            {
                name => 'pve-ha-crm',
                single_rec => 'disable',
                single_text => 'Not needed on single node — can be disabled to reduce overhead',
                cluster_rec => 'keep',
                cluster_text => 'Required for HA resource management',
            },
            {
                name => 'pve-ha-lrm',
                single_rec => 'disable',
                single_text => 'Not needed on single node — can be disabled to reduce overhead',
                cluster_rec => 'keep',
                cluster_text => 'Required for local HA resource management',
            },
            {
                name => 'pve-firewall',
                single_rec => 'optional',
                single_text => 'Optional — disable if using external firewall',
                cluster_rec => 'optional',
                cluster_text => 'Optional — disable if using external firewall',
            },
            {
                name => 'spiceproxy',
                single_rec => 'optional',
                single_text => 'Only needed for SPICE console — disable if using noVNC only',
                cluster_rec => 'optional',
                cluster_text => 'Only needed for SPICE console — disable if using noVNC only',
            },
        );

        foreach my $svc (@svc_list) {
            my $active = 0;
            my $enabled = 0;

            eval {
                my $out = '';
                run_command(
                    ['systemctl', 'is-active', $svc->{name}],
                    outfunc => sub { $out .= $_[0]; },
                    noerr => 1,
                    timeout => 5,
                );
                $active = ($out =~ /^active/) ? 1 : 0;
            };

            eval {
                my $out = '';
                run_command(
                    ['systemctl', 'is-enabled', $svc->{name}],
                    outfunc => sub { $out .= $_[0]; },
                    noerr => 1,
                    timeout => 5,
                );
                $enabled = ($out =~ /^enabled/) ? 1 : 0;
            };

            my $rec      = $is_single ? $svc->{single_rec}  : $svc->{cluster_rec};
            my $rec_text = $is_single ? $svc->{single_text} : $svc->{cluster_text};

            push @services, {
                name                => $svc->{name},
                active              => $active,
                enabled             => $enabled,
                recommendation      => $rec,
                recommendation_text => $rec_text,
            };
        }

        return {
            hostname       => $hostname,
            node_count     => $node_count,
            quorate        => $quorate ? 1 : 0,
            expected_votes => $expected_votes,
            total_votes    => $total_votes,
            services       => \@services,
        };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/single-node-apply
# Apply single-node optimizations
# ============================================================
__PACKAGE__->register_method({
    name      => 'single_node_apply',
    path      => 'single-node-apply',
    method    => 'POST',
    description => 'Apply or revert single-node optimizations (disable/enable HA services).',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            action => {
                type        => 'string',
                description => 'Action to perform.',
                enum        => ['disable-ha', 'enable-ha'],
            },
        },
    },
    returns => {
        type       => 'object',
        properties => {
            success => { type => 'boolean' },
            message => { type => 'string' },
        },
    },
    code => sub {
        my ($param) = @_;

        my $action = $param->{action};
        my @results;

        my @ha_services = ('pve-ha-crm', 'pve-ha-lrm');

        if ($action eq 'disable-ha') {
            foreach my $svc (@ha_services) {
                eval {
                    run_command(['systemctl', 'disable', '--now', $svc], timeout => 15);
                };
                if ($@) {
                    push @results, "$svc: failed ($@)";
                } else {
                    push @results, "$svc: disabled and stopped";
                }
            }
        }

        if ($action eq 'enable-ha') {
            foreach my $svc (@ha_services) {
                eval {
                    run_command(['systemctl', 'enable', '--now', $svc], timeout => 15);
                };
                if ($@) {
                    push @results, "$svc: failed ($@)";
                } else {
                    push @results, "$svc: enabled and started";
                }
            }
        }

        my $message = join('. ', @results) . '.';
        my $all_ok = !grep { /failed/ } @results;

        return {
            success => $all_ok ? 1 : 0,
            message => $message,
        };
    },
});

# ################################################################
# MODULE: Simple Firewall
# ################################################################

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/firewall-overview
# ============================================================
__PACKAGE__->register_method({
    name      => 'firewall_overview',
    path      => 'firewall-overview',
    method    => 'GET',
    description => 'Get firewall status overview: DC/host status, backend, guest firewall states.',
    permissions => {
        check => ['perm', '/', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => {
        type       => 'object',
        properties => {
            datacenter_enabled => { type => 'boolean' },
            host_enabled       => { type => 'boolean' },
            backend            => { type => 'string' },
            guests             => {
                type  => 'array',
                items => {
                    type       => 'object',
                    properties => {
                        vmid             => { type => 'integer' },
                        name             => { type => 'string' },
                        type             => { type => 'string' },
                        firewall_enabled => { type => 'boolean' },
                        rule_count       => { type => 'integer' },
                        policy_in        => { type => 'string' },
                    },
                },
            },
        },
    },
    code => sub {
        my ($param) = @_;

        my $node = $param->{node};

        # --- Datacenter firewall status ---
        my $dc_enabled = 0;
        my $cluster_fw = '/etc/pve/firewall/cluster.fw';
        if (-f $cluster_fw) {
            my $content = '';
            eval { $content = file_get_contents($cluster_fw); };
            if ($content =~ /^\s*enable:\s*1\s*$/m) {
                $dc_enabled = 1;
            }
        }

        # --- Host firewall status ---
        my $host_enabled = 0;
        my $host_fw = "/etc/pve/nodes/$node/host.fw";
        if (-f $host_fw) {
            my $content = '';
            eval { $content = file_get_contents($host_fw); };
            # Host firewall is enabled if not explicitly disabled
            # (inherits from DC if no local override)
            if ($content =~ /^\s*enable:\s*1\s*$/m) {
                $host_enabled = 1;
            }
        }
        # If host.fw doesn't exist but DC is enabled, host inherits
        $host_enabled = $dc_enabled if !-f $host_fw;

        # --- Backend detection ---
        my $backend = 'iptables';
        my $node_options = "/etc/pve/nodes/$node/host.fw";
        if (-f $node_options) {
            my $content = '';
            eval { $content = file_get_contents($node_options); };
            if ($content =~ /^\s*nftables:\s*1\s*$/m) {
                $backend = 'nftables';
            }
        }
        # Note: proxmox-firewall.service runs on every PVE 8.2+/9 host but only
        # applies rules when 'nftables: 1' is set in host.fw, so the option decides.

        # --- Guest firewall overview ---
        my @guests;

        # Scan QEMU VMs
        my $qemu_dir = '/etc/pve/qemu-server';
        if (-d $qemu_dir && opendir(my $dh, $qemu_dir)) {
            while (my $f = readdir($dh)) {
                next unless $f =~ /^(\d+)\.conf$/;
                my $vmid = int($1);
                my $info = _get_guest_firewall_info($vmid, 'qemu');
                push @guests, $info if $info;
            }
            closedir($dh);
        }

        # Scan LXC CTs
        my $lxc_dir = '/etc/pve/lxc';
        if (-d $lxc_dir && opendir(my $dh, $lxc_dir)) {
            while (my $f = readdir($dh)) {
                next unless $f =~ /^(\d+)\.conf$/;
                my $vmid = int($1);
                my $info = _get_guest_firewall_info($vmid, 'lxc');
                push @guests, $info if $info;
            }
            closedir($dh);
        }

        @guests = sort { $a->{vmid} <=> $b->{vmid} } @guests;

        return {
            datacenter_enabled => $dc_enabled ? 1 : 0,
            host_enabled       => $host_enabled ? 1 : 0,
            backend            => $backend,
            guests             => \@guests,
        };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/firewall-preset
# Apply a firewall rule preset
# ============================================================
__PACKAGE__->register_method({
    name      => 'firewall_preset',
    path      => 'firewall-preset',
    method    => 'POST',
    description => 'Apply a firewall preset (adds rules to cluster.fw).',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            preset => {
                type        => 'string',
                description => 'Preset to apply.',
                enum        => [
                    'webserver', 'ssh', 'mail', 'dns',
                    'database', 'monitoring', 'pveaccess', 'lockdown',
                ],
            },
        },
    },
    returns => {
        type       => 'object',
        properties => {
            success    => { type => 'boolean' },
            message    => { type => 'string' },
            rules_added => { type => 'integer', optional => 1 },
        },
    },
    code => sub {
        my ($param) = @_;

        my $preset = $param->{preset};

        # Define presets: each is an array of rule lines for cluster.fw [RULES] section
        my $presets = {
            webserver => {
                name  => 'Web Server',
                rules => [
                    'IN ACCEPT -p tcp -dport 80 -log nolog # HTTP (homelab-preset:webserver)',
                    'IN ACCEPT -p tcp -dport 443 -log nolog # HTTPS (homelab-preset:webserver)',
                ],
            },
            ssh => {
                name  => 'SSH',
                rules => [
                    'IN ACCEPT -p tcp -dport 22 -log nolog # SSH (homelab-preset:ssh)',
                ],
            },
            mail => {
                name  => 'Mail Server',
                rules => [
                    'IN ACCEPT -p tcp -dport 25 -log nolog # SMTP (homelab-preset:mail)',
                    'IN ACCEPT -p tcp -dport 587 -log nolog # SMTP Submission (homelab-preset:mail)',
                    'IN ACCEPT -p tcp -dport 993 -log nolog # IMAPS (homelab-preset:mail)',
                    'IN ACCEPT -p tcp -dport 995 -log nolog # POP3S (homelab-preset:mail)',
                ],
            },
            dns => {
                name  => 'DNS',
                rules => [
                    'IN ACCEPT -p tcp -dport 53 -log nolog # DNS TCP (homelab-preset:dns)',
                    'IN ACCEPT -p udp -dport 53 -log nolog # DNS UDP (homelab-preset:dns)',
                ],
            },
            database => {
                name  => 'Database',
                rules => [
                    'IN ACCEPT -p tcp -dport 3306 -log nolog # MySQL (homelab-preset:database)',
                    'IN ACCEPT -p tcp -dport 5432 -log nolog # PostgreSQL (homelab-preset:database)',
                ],
            },
            monitoring => {
                name  => 'Monitoring',
                rules => [
                    'IN ACCEPT -p tcp -dport 3000 -log nolog # Grafana (homelab-preset:monitoring)',
                    'IN ACCEPT -p tcp -dport 9090 -log nolog # Prometheus (homelab-preset:monitoring)',
                    'IN ACCEPT -p tcp -dport 9100 -log nolog # Node Exporter (homelab-preset:monitoring)',
                ],
            },
            pveaccess => {
                name  => 'PVE Access',
                rules => [
                    'IN ACCEPT -p tcp -dport 8006 -log nolog # PVE Web GUI (homelab-preset:pveaccess)',
                    'IN ACCEPT -p tcp -dport 22 -log nolog # SSH (homelab-preset:pveaccess)',
                    'IN ACCEPT -p tcp -dport 3128 -log nolog # SPICE Proxy (homelab-preset:pveaccess)',
                ],
            },
            lockdown => {
                name  => 'Lockdown',
                rules => [
                    'IN ACCEPT -p tcp -dport 8006 -log nolog # PVE GUI only (homelab-preset:lockdown)',
                ],
            },
        };

        my $p = $presets->{$preset};
        die "Unknown preset '$preset'.\n" unless $p;

        my $cluster_fw = '/etc/pve/firewall/cluster.fw';

        # Read-modify-write under the cluster firewall lock (same lock the PVE
        # firewall API uses), so concurrent GUI edits are not lost.
        my $new_rules = PVE::Cluster::cfs_lock_firewall('cluster', 10, sub {
            my $content = -f $cluster_fw ? file_get_contents($cluster_fw) : '';

            # Skip rules whose exact line already exists
            my @new = grep {
                my $re = quotemeta($_);
                $content !~ /^\s*$re\s*$/m;
            } @{$p->{rules}};
            return [] if !@new;

            # Ensure [RULES] section exists
            $content .= "\n[RULES]\n" if $content !~ /^\[RULES\]/m;

            # Insert at the top of [RULES] (rules are evaluated top-down)
            my $rules_block = "# -- homelab-preset:$preset ($p->{name}) --\n" . join("\n", @new) . "\n";
            $content =~ s/^(\[RULES\][^\n]*\n)/$1\n$rules_block/m;

            mkdir('/etc/pve/firewall', 0755) if !-d '/etc/pve/firewall';
            PVE::Tools::file_set_contents($cluster_fw, $content);
            return \@new;
        });
        die $@ if $@;

        if (!@$new_rules) {
            return {
                success     => 1,
                message     => "Preset '$p->{name}' rules already exist. No changes made.",
                rules_added => 0,
            };
        }

        return {
            success     => 1,
            message     => "Preset '$p->{name}' applied: " . scalar(@$new_rules) . " rule(s) added.",
            rules_added => scalar(@$new_rules),
        };
    },
});

# ################################################################
# MODULE: Reverse Proxy Manager (NPMplus · Hotte in an LXC)
# ################################################################

my $PROXY_CONFIG_DIR = '/etc/pve/homelab-tools';
my $PROXY_CONFIG_FILE = "$PROXY_CONFIG_DIR/npmplus.json";        # { ctid, port }
my $PROXY_PRIV_DIR = '/etc/pve/priv/homelab-tools';               # root only
my $PROXY_CRED_FILE = "$PROXY_PRIV_DIR/npmplus-credentials.json"; # { email, password }
my $PROXY_LOCK_DOMAIN = 'homelab-tools';

# Installer of NPMplus · Hotte, pinned to a reviewed commit so no unreviewed
# code from GitHub runs as root on the host. Override per call with 'installer-ref'.
my $NPMPLUS_REPO_RAW = 'https://raw.githubusercontent.com/Hotte512/NPMplus';
my $NPMPLUS_INSTALLER_REF = '50816ca8193ff9ce648aebedbb3fc19298e9f3ac';

# Cookie jar inside the CT (NPMplus returns the API token only as httpOnly cookie)
my $NPMPLUS_COOKIE_JAR = '/root/.pve-homelab-tools.cookies';

# POSIX sh, runs inside the NPMplus CT via 'pct exec'. stdin line 1: login JSON,
# line 2: request body JSON (may be empty). Credentials never appear in argv.
# Arg 5 'fresh' drops the cookie jar first (used to verify new credentials).
# Output: response body, then a last line with the HTTP status code.
my $NPMPLUS_API_SH = <<'SH';
set -eu
m="$1"; p="$2"; port="$3"; jar="$4"
[ "${5:-}" = fresh ] && rm -f "$jar"
IFS= read -r login || login=""
IFS= read -r body || body=""
base="https://127.0.0.1:$port/api"
umask 077
req() {
    if [ -n "$body" ]; then
        printf '%s' "$body" | curl -sk -b "$jar" -X "$m" -H 'Content-Type: application/json' \
            --data-binary @- -w '\n%{http_code}' "$base$p"
    else
        curl -sk -b "$jar" -X "$m" -w '\n%{http_code}' "$base$p"
    fi
}
out=""
if [ -s "$jar" ]; then out=$(req || true); fi
code=$(printf '%s' "$out" | tail -n1)
if [ -z "$out" ] || [ "$code" = 401 ]; then
    lc=$(printf '%s' "$login" | curl -sk -c "$jar" -o /dev/null -w '%{http_code}' \
        -H 'Content-Type: application/json' --data-binary @- "$base/tokens" || true)
    if [ "$lc" != 200 ]; then
        printf 'login failed\n%s\n' "LOGIN$lc"
        exit 0
    fi
    out=$(req || true)
fi
printf '%s\n' "$out"
SH

# ---- Proxy helpers ----

sub _proxy_get_config {
    return {} if !-f $PROXY_CONFIG_FILE;
    my $cfg = eval { decode_json(file_get_contents($PROXY_CONFIG_FILE)) };
    return (ref($cfg) eq 'HASH') ? $cfg : {};
}

sub _proxy_save_config {
    my ($cfg) = @_;
    PVE::Cluster::cfs_lock_domain($PROXY_LOCK_DOMAIN, 10, sub {
        mkdir($PROXY_CONFIG_DIR, 0755) if !-d $PROXY_CONFIG_DIR;
        PVE::Tools::file_set_contents($PROXY_CONFIG_FILE, JSON->new->canonical->pretty->encode($cfg));
    });
    die $@ if $@;
}

sub _proxy_get_ctid {
    my $ctid = _proxy_get_config()->{ctid};
    return ($ctid && $ctid =~ /^\d+$/) ? int($ctid) : undef;
}

sub _proxy_port {
    my $port = _proxy_get_config()->{port};
    return ($port && $port =~ /^\d+$/) ? int($port) : 81;
}

sub _proxy_get_credentials {
    return undef if !-f $PROXY_CRED_FILE;
    my $c = eval { decode_json(file_get_contents($PROXY_CRED_FILE)) };
    return (ref($c) eq 'HASH' && $c->{email} && defined($c->{password})) ? $c : undef;
}

sub _proxy_save_credentials {
    my ($email, $password) = @_;
    mkdir($PROXY_PRIV_DIR, 0700) if !-d $PROXY_PRIV_DIR;
    PVE::Tools::file_set_contents($PROXY_CRED_FILE,
        encode_json({ email => $email, password => $password }), 0600);
}

sub _proxy_ct_running {
    my ($ctid) = @_;
    return 0 unless $ctid;
    my $out = '';
    eval {
        run_command(['pct', 'status', $ctid],
            outfunc => sub { $out .= $_[0]; }, noerr => 1, timeout => 5);
    };
    return ($out =~ /status:\s*running/) ? 1 : 0;
}

sub _proxy_ct_ip {
    my ($ctid) = @_;
    my $ip = '';
    eval {
        run_command(['pct', 'exec', $ctid, '--', 'sh', '-c',
                q{ip -4 addr show dev eth0 2>/dev/null | awk '$1 == "inet" {sub(/\/.*/, "", $2); print $2; exit}'}],
            outfunc => sub { $ip .= $_[0]; }, noerr => 1, timeout => 10);
    };
    return $ip =~ /^(\d{1,3}(?:\.\d{1,3}){3})$/ ? $1 : '';
}

# Unauthenticated health check: GET /api -> { status: "OK", setup: <admin exists> }
sub _proxy_health {
    my ($ctid, $port) = @_;
    my $out = '';
    eval {
        run_command(['pct', 'exec', $ctid, '--', 'curl', '-sk', '--max-time', '5', "https://127.0.0.1:$port/api"],
            outfunc => sub { $out .= $_[0]; }, noerr => 1, timeout => 15);
    };
    my $data = eval { decode_json($out) };
    return undef if ref($data) ne 'HASH' || ($data->{status} // '') ne 'OK';
    return $data;
}

# Call the NPMplus API inside the CT. Returns the decoded JSON (or undef for empty bodies).
sub _npm_api {
    my ($method, $path, $body, $cred_override) = @_;

    my $ctid = _proxy_get_ctid() or die "NPMplus LXC not configured.\n";
    die "LXC CT $ctid is not running.\n" if !_proxy_ct_running($ctid);
    my $cred = $cred_override // _proxy_get_credentials()
        or die "No NPMplus login stored. Enter it in the Reverse Proxy tab.\n";
    die "Invalid API path.\n" if $path !~ m!^/[A-Za-z0-9/_\-?=&.,\[\]]*$!;

    my $input = encode_json({ identity => $cred->{email}, secret => $cred->{password} }) . "\n"
        . (defined($body) ? encode_json($body) : '') . "\n";

    my $out = '';
    run_command(
        ['pct', 'exec', $ctid, '--', 'sh', '-c', $NPMPLUS_API_SH, 'sh',
            $method, $path, _proxy_port(), $NPMPLUS_COOKIE_JAR, ($cred_override ? 'fresh' : 'reuse')],
        input => $input,
        outfunc => sub { $out .= "$_[0]\n"; },
        timeout => 120,
    );

    $out =~ s/\n+$//;
    my @lines = split(/\n/, $out);
    my $code = pop(@lines) // '';
    my $text = join("\n", @lines);

    if ($code =~ /^LOGIN(\d*)$/) {
        die "NPMplus login failed (HTTP $1). Check e-mail/password; accounts with 2FA (TOTP) cannot be used by the API.\n"
            if $1 ne '000';
        die "NPMplus is not reachable inside CT $ctid (port " . _proxy_port() . ").\n";
    }
    die "Unexpected answer from NPMplus API.\n" if $code !~ /^\d{3}$/;

    my $data = length($text) ? eval { decode_json($text) } : undef;
    if ($code >= 400) {
        my $msg = (ref($data) eq 'HASH' && ref($data->{error}) eq 'HASH') ? $data->{error}->{message} : $text;
        $msg //= '';
        $msg =~ s/[\r\n]+/ /g;
        $msg .= ' (is 2FA/TOTP enabled for this account? Use an account without 2FA.)' if $code == 401;
        die "NPMplus API $method $path failed (HTTP $code): " . substr($msg, 0, 300) . "\n";
    }
    return $data;
}

sub _proxy_parse_domains {
    my ($str) = @_;
    my @d = grep { length } split(/[\s,]+/, $str // '');
    die "At least one domain is required.\n" if !@d;
    die "At most 100 domains.\n" if @d > 100;
    foreach my $domain (@d) {
        die "Invalid domain '$domain'.\n"
            if $domain !~ /^(\*\.)?([A-Za-z0-9]([A-Za-z0-9\-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$/;
    }
    return [map { lc } @d];
}

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/proxy-status
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_status',
    path      => 'proxy-status',
    method    => 'GET',
    description => 'Get NPMplus LXC status.',
    permissions => {
        check => ['perm', '/', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;

        my $ctid = _proxy_get_ctid();
        my $port = _proxy_port();
        my $res = {
            configured      => $ctid ? 1 : 0,
            ctid            => $ctid,
            port            => $port,
            running         => 0,
            npmplus_running => 0,
            admin_setup     => 0,
            credentials_set => _proxy_get_credentials() ? 1 : 0,
            ip              => '',
            installer_ref   => $NPMPLUS_INSTALLER_REF,
        };
        return $res if !$ctid;

        $res->{exists} = -f "/etc/pve/lxc/$ctid.conf" ? 1 : 0;
        $res->{running} = _proxy_ct_running($ctid);
        return $res if !$res->{running};

        $res->{ip} = _proxy_ct_ip($ctid);
        if (my $h = _proxy_health($ctid, $port)) {
            $res->{npmplus_running} = 1;
            $res->{admin_setup} = $h->{setup} ? 1 : 0;
        }
        return $res;
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-config
# Use an existing NPMplus LXC and/or store the NPMplus login
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_config',
    path      => 'proxy-config',
    method    => 'POST',
    description => 'Set the NPMplus LXC (existing container) and/or the NPMplus login used by the plugin.',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            ctid => get_standard_option('pve-vmid', { optional => 1,
                description => 'Container that runs NPMplus.' }),
            port => {
                type => 'integer', minimum => 1, maximum => 65535, optional => 1,
                description => 'NPMplus admin port inside the container (default 81).',
            },
            email => {
                type => 'string', optional => 1, maxLength => 254,
                pattern => '[^\s@]+@[^\s@]+',
                description => 'NPMplus login e-mail (use an account without 2FA).',
            },
            password => {
                type => 'string', optional => 1, minLength => 1, maxLength => 256,
                description => 'NPMplus login password. Stored root-only in /etc/pve/priv.',
            },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;

        my @done;
        if (defined($param->{ctid}) || defined($param->{port})) {
            my $cfg = _proxy_get_config();
            if (defined(my $ctid = $param->{ctid})) {
                die "CT $ctid does not exist on this node.\n" if !-f "/etc/pve/lxc/$ctid.conf";
                $cfg->{ctid} = int($ctid);
            }
            $cfg->{port} = int($param->{port}) if defined($param->{port});
            _proxy_save_config($cfg);
            push @done, "container set to CT $cfg->{ctid}";
        }

        if (defined($param->{email}) || defined($param->{password})) {
            die "E-mail and password are both required.\n"
                if !defined($param->{email}) || !defined($param->{password});
            my $cred = { email => $param->{email}, password => $param->{password} };
            # verify before storing
            _npm_api('GET', '/nginx/proxy-hosts', undef, $cred);
            _proxy_save_credentials($cred->{email}, $cred->{password});
            push @done, 'login verified and stored';
        }

        die "Nothing to change.\n" if !@done;
        return { success => 1, message => ucfirst(join(', ', @done)) . '.' };
    },
});

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/proxy-routes
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_routes',
    path      => 'proxy-routes',
    method    => 'GET',
    description => 'List NPMplus proxy hosts.',
    permissions => {
        check => ['perm', '/', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => { type => 'array', items => { type => 'object' } },
    code => sub {
        my ($param) = @_;

        my $hosts = _npm_api('GET', '/nginx/proxy-hosts?expand=certificate,access_lists') // [];
        my $res = [];
        foreach my $h (@$hosts) {
            next if ref($h) ne 'HASH';
            push @$res, {
                id             => $h->{id},
                domains        => join(', ', @{ $h->{domain_names} // [] }),
                forward_scheme => $h->{forward_scheme} // '',
                forward_host   => $h->{forward_host} // '',
                forward_port   => $h->{forward_port} // 0,
                ssl            => ($h->{certificate_id} // 0) ? 1 : 0,
                certificate    => (ref($h->{certificate}) eq 'HASH') ? ($h->{certificate}->{nice_name} // '') : '',
                ssl_forced     => $h->{ssl_forced} ? 1 : 0,
                enabled        => $h->{enabled} ? 1 : 0,
                online         => $h->{npmplus_nginx_online} ? 1 : 0,
                access_lists   => join(', ', map { $_->{name} // () } @{ $h->{access_lists} // [] }),
                description    => $h->{npmplus_description} // '',
            };
        }
        return $res;
    },
});

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/proxy-access-lists
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_access_lists',
    path      => 'proxy-access-lists',
    method    => 'GET',
    description => 'List NPMplus access lists (for the route dialog).',
    permissions => {
        check => ['perm', '/', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => { type => 'array', items => { type => 'object' } },
    code => sub {
        my $lists = _npm_api('GET', '/nginx/access-lists') // [];
        return [map { { id => $_->{id}, name => $_->{name} // "#$_->{id}" } } grep { ref($_) eq 'HASH' } @$lists];
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-route
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_route_add',
    path      => 'proxy-route',
    method    => 'POST',
    description => 'Create an NPMplus proxy host.',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            domains => {
                type => 'string', maxLength => 4096,
                description => 'Domain name(s), comma or space separated (e.g. app.example.com).',
            },
            forward_scheme => {
                type => 'string', enum => ['http', 'https'], optional => 1, default => 'http',
                description => 'Scheme of the upstream.',
            },
            forward_host => {
                type => 'string', maxLength => 253,
                pattern => '(?:[A-Za-z0-9.\-]+|\[[0-9A-Fa-f:.]+\])',
                description => 'Upstream host name or IP.',
            },
            forward_port => {
                type => 'integer', minimum => 1, maximum => 65535,
                description => 'Upstream port.',
            },
            ssl => {
                type => 'boolean', optional => 1, default => 1,
                description => "Request a new Let's Encrypt certificate (HTTP challenge).",
            },
            ssl_forced => {
                type => 'boolean', optional => 1, default => 1,
                description => 'Redirect HTTP to HTTPS (only with ssl).',
            },
            access_list_id => {
                type => 'integer', minimum => 1, optional => 1,
                description => 'NPMplus access list to apply.',
            },
            description => {
                type => 'string', maxLength => 255, optional => 1,
                description => 'Description shown in NPMplus.',
            },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;

        my $domains = _proxy_parse_domains($param->{domains});
        my $ssl = $param->{ssl} // 1;
        die "Wildcard domains need a DNS-challenge certificate - create the host in the NPMplus UI.\n"
            if $ssl && grep { /^\*\./ } @$domains;

        my $body = {
            domain_names   => $domains,
            forward_scheme => $param->{forward_scheme} // 'http',
            forward_host   => $param->{forward_host},
            forward_port   => int($param->{forward_port}),
            certificate_id => $ssl ? 'new' : 0,
            ssl_forced     => ($ssl && ($param->{ssl_forced} // 1)) ? JSON::true : JSON::false,
        };
        $body->{npmplus_access_list_ids} = [int($param->{access_list_id})] if $param->{access_list_id};
        $body->{npmplus_description} = $param->{description} if defined($param->{description}) && length($param->{description});

        my $res = _npm_api('POST', '/nginx/proxy-hosts', $body);
        my $id = (ref($res) eq 'HASH') ? $res->{id} : '?';

        return {
            success => 1,
            id      => $id,
            message => "Proxy host #$id created for " . join(', ', @$domains)
                . ($ssl ? " (certificate requested)." : "."),
        };
    },
});

# ============================================================
# DELETE /api2/json/nodes/{node}/homelab-tools/proxy-route
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_route_delete',
    path      => 'proxy-route',
    method    => 'DELETE',
    description => 'Delete an NPMplus proxy host (its certificate stays in NPMplus).',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => {
                type => 'integer', minimum => 1,
                description => 'Proxy host ID.',
            },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $id = int($param->{id});
        _npm_api('DELETE', "/nginx/proxy-hosts/$id");
        return { success => 1, message => "Proxy host #$id deleted." };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-create-lxc
# Create an LXC with NPMplus · Hotte via its own Proxmox installer
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_create_lxc',
    path      => 'proxy-create-lxc',
    method    => 'POST',
    description => 'Create a new LXC with NPMplus · Hotte (runs install/proxmox.sh of the project). Returns a task UPID.',
    protected  => 1,
    permissions => {
        description => 'Requires Sys.Modify on / and VM.Allocate on /vms/{ctid}.',
        check => ['and',
            ['perm', '/', ['Sys.Modify']],
            ['perm', '/vms/{ctid}', ['VM.Allocate']],
        ],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            ctid => get_standard_option('pve-vmid'),
            hostname => {
                type => 'string', format => 'dns-name', optional => 1, default => 'npmplus-hotte',
                description => 'Container hostname.',
            },
            os => {
                type => 'string', enum => ['alpine', 'debian'], optional => 1, default => 'alpine',
                description => 'Container OS (installer supports Alpine and Debian 12).',
            },
            storage => get_standard_option('pve-storage-id', {
                description => 'Storage for rootfs.', optional => 1, default => 'local-lvm',
            }),
            'template-storage' => get_standard_option('pve-storage-id', {
                description => 'Storage for the template.', optional => 1, default => 'local',
            }),
            bridge => {
                type => 'string', format => 'pve-iface', optional => 1, default => 'vmbr0',
                description => 'Network bridge.',
            },
            vlan => {
                type => 'integer', minimum => 1, maximum => 4094, optional => 1,
                description => 'VLAN tag.',
            },
            ip => {
                type => 'string', optional => 1, default => 'dhcp',
                pattern => '(?:dhcp|\d{1,3}(?:\.\d{1,3}){3}/\d{1,2})',
                description => 'IPv4 in CIDR notation or "dhcp".',
            },
            gateway => {
                type => 'string', format => 'ipv4', optional => 1,
                description => 'Gateway (static IP only).',
            },
            'acme-email' => {
                type => 'string', optional => 1, maxLength => 254, pattern => '[^\s@]+@[^\s@]+',
                description => "E-mail for Let's Encrypt.",
            },
            crowdsec => {
                type => 'boolean', optional => 1, default => 0,
                description => 'Also install CrowdSec.',
            },
            'unifi-guard' => {
                type => 'boolean', optional => 1, default => 0,
                description => 'Also install the UniFi API Guard.',
            },
            'auto-update' => {
                type => 'boolean', optional => 1, default => 1,
                description => 'Daily image updates inside the container.',
            },
            'installer-ref' => {
                type => 'string', optional => 1, pattern => '[A-Za-z0-9._/\-]{1,100}',
                description => 'Git commit/branch of github.com/Hotte512/NPMplus to install from (default: pinned commit).',
            },
        },
    },
    returns => { type => 'string', description => 'Task UPID.' },
    code => sub {
        my ($param) = @_;

        my $rpcenv = PVE::RPCEnvironment::get();
        my $authuser = $rpcenv->get_user();

        my $ctid = $param->{ctid};
        die "CT/VM $ctid already exists.\n"
            if -e "/etc/pve/lxc/$ctid.conf" || -e "/etc/pve/qemu-server/$ctid.conf"
                || PVE::Cluster::get_vmlist()->{ids}->{$ctid};
        my $ip = $param->{ip} // 'dhcp';
        die "Gateway is required for a static IP.\n" if $ip ne 'dhcp' && !$param->{gateway};

        my $ref = $param->{'installer-ref'} // $NPMPLUS_INSTALLER_REF;
        die "Invalid installer ref.\n" if $ref =~ /\.\./;
        my $raw_base = "$NPMPLUS_REPO_RAW/$ref/install";
        my $yn = sub { $_[0] ? 'yes' : 'no' };

        my %env = (
            NONINTERACTIVE   => 1,
            RAW_BASE         => $raw_base,
            CTID             => $ctid,
            CT_HOSTNAME      => $param->{hostname} // 'npmplus-hotte',
            CT_OS            => $param->{os} // 'alpine',
            TEMPLATE_STORAGE => $param->{'template-storage'} // 'local',
            ROOTFS_STORAGE   => $param->{storage} // 'local-lvm',
            BRIDGE           => $param->{bridge} // 'vmbr0',
            VLAN             => $param->{vlan} // '',
            IP               => $ip,
            GATEWAY          => $ip eq 'dhcp' ? '' : $param->{gateway},
            UNPRIVILEGED     => 'yes',
            ONBOOT           => 'yes',
            ACME_EMAIL       => $param->{'acme-email'} // '',
            CROWDSEC         => $yn->($param->{crowdsec}),
            UNIFI_GUARD      => $yn->($param->{'unifi-guard'}),
            AUTO_UPDATE      => $yn->($param->{'auto-update'} // 1),
            AUTO_OS_UPDATE   => 'no',
        );

        my $worker = sub {
            my $tmpdir = "/tmp/homelab-npmplus-$$";
            mkdir($tmpdir, 0700) or die "mkdir $tmpdir: $!\n";
            my $script = "$tmpdir/proxmox.sh";
            my $installer = "$tmpdir/install.sh";

            eval {
                print "Downloading installer from $raw_base\n";
                run_command(['curl', '-fsSL', '--max-time', '60', '-o', $script, "$raw_base/proxmox.sh"], timeout => 90);
                # proxmox.sh copies install.sh from its own directory if present -> same pinned ref
                run_command(['curl', '-fsSL', '--max-time', '60', '-o', $installer, "$raw_base/install.sh"], timeout => 90);
                foreach my $f ($script, $installer) {
                    my $head = PVE::Tools::file_read_firstline($f) // '';
                    die "Downloaded $f does not look like a bash script.\n" if $head !~ m{^#!.*bash};
                }

                local @ENV{keys %env} = values %env;
                local $ENV{TERM} = 'dumb';
                run_command(['bash', $script], timeout => 3600,
                    outfunc => sub { print "$_[0]\n"; }, errfunc => sub { print "$_[0]\n"; });
            };
            my $err = $@;
            unlink($script, $installer);
            rmdir($tmpdir);
            die $err if $err;

            _proxy_save_config({ %{ _proxy_get_config() }, ctid => int($ctid), port => 81 });
            print "\nCT $ctid is ready. Open NPMplus at https://<CT-IP>:81, create the admin account,\n";
            print "then enter that login in the Reverse Proxy tab.\n";
        };

        return $rpcenv->fork_worker('homelabnpm', $ctid, $authuser, $worker);
    },
});

# ################################################################
# HELPER FUNCTIONS
# ################################################################

# ---- Storage helpers ----

sub _is_mounted {
    my ($path) = @_;
    return 0 unless defined $path && -d $path;
    my $mounts = '';
    eval { $mounts = file_get_contents('/proc/mounts'); };
    return 0 if $@;
    $path =~ s|/+$||;
    foreach my $line (split(/\n/, $mounts)) {
        my @fields = split(/\s+/, $line);
        my $mp = $fields[1] // '';
        $mp =~ s|/+$||;
        return 1 if $mp eq $path;
    }
    return 0;
}

sub _is_stale {
    my ($path) = @_;
    my $stale = 0;
    eval {
        local $SIG{ALRM} = sub { die "timeout\n"; };
        alarm(3);
        stat($path);
        alarm(0);
    };
    if ($@) {
        alarm(0);
        $stale = 1 if $@ =~ /timeout/;
    }
    return $stale;
}

sub _storage_has_active_backups {
    my ($sid) = @_;
    # Conservative: any running vzdump task on this node may write to the storage.
    my $node = PVE::INotify::nodename();
    return scalar(grep { $_->{alive} } @{_get_active_vzdump_tasks($node)}) ? 1 : 0;
}

# ---- Backup helpers ----

# Running vzdump worker tasks on this node, from the PVE task list.
# /var/log/pve/tasks/active lines: "<UPID> <saved 0|1>[ <endtime hex> <status>]"
sub _get_active_vzdump_tasks {
    my ($node) = @_;
    my @tasks;

    my $content = '';
    eval { $content = file_get_contents('/var/log/pve/tasks/active'); };

    foreach my $line (split(/\n/, $content)) {
        next if $line !~ m/^(\S+)\s(0|1)(\s([0-9A-Fa-f]{8}))?/;
        my ($upid, $endtime) = ($1, $4);
        next if $endtime; # finished
        my $task = PVE::Tools::upid_decode($upid, 1) or next;
        next if $task->{type} ne 'vzdump';
        next if $node && $task->{node} ne $node;
        push @tasks, {
            upid      => $upid,
            pid       => $task->{pid},
            pstart    => $task->{pstart},
            starttime => $task->{starttime},
            vmid      => ($task->{id} && $task->{id} =~ /^\d+$/) ? int($task->{id}) : undef,
            alive     => PVE::ProcFSTools::check_process_running($task->{pid}, $task->{pstart}) ? 1 : 0,
        };
    }

    # Fallback: vzdump started on the CLI (not a worker task)
    if (!@tasks) {
        foreach my $pid (_find_vzdump_pids(undef)) {
            push @tasks, {
                pid       => $pid,
                starttime => _get_pid_starttime($pid),
                vmid      => _get_vzdump_vmid($pid),
                alive     => 1,
            };
        }
    }

    return \@tasks;
}

sub _read_cmdline {
    my ($pid) = @_;
    my $raw = eval { file_get_contents("/proc/$pid/cmdline") } // '';
    return split(/\0/, $raw);
}

# Is this argv a vzdump process (CLI "vzdump ..." or a "task UPID:...:vzdump:..." worker)?
sub _is_vzdump_argv {
    my (@argv) = @_;
    return 0 if !@argv;
    return 1 if $argv[0] =~ m!(^|/)vzdump$!;
    return 1 if $argv[0] =~ m!(^|/)perl$! && defined($argv[1]) && $argv[1] =~ m!(^|/)vzdump$!;
    return 1 if "@argv" =~ m/^task UPID:[^:]+:[0-9A-Fa-f]{8}:[0-9A-Fa-f]{8,9}:[0-9A-Fa-f]{8}:vzdump:/;
    return 0;
}

sub _find_vzdump_pids {
    my ($vmid) = @_;
    my @pids;
    opendir(my $dh, '/proc') or return @pids;
    while (my $entry = readdir($dh)) {
        next unless $entry =~ /^\d+$/;
        next if $entry == $$;
        my @argv = _read_cmdline($entry);
        next if !_is_vzdump_argv(@argv);
        if (defined($vmid)) {
            # match the VMID as a whole argument or as the UPID id field
            next if !grep { $_ eq $vmid } @argv
                and "@argv" !~ m/:vzdump:\Q$vmid\E:/;
        }
        push @pids, int($entry);
    }
    closedir($dh);
    return @pids;
}

sub _get_vzdump_vmid {
    my ($pid) = @_;
    my @argv = _read_cmdline($pid);
    return int($1) if "@argv" =~ m/:vzdump:(\d+):/;
    foreach my $a (@argv[1 .. $#argv]) {
        return int($a) if defined($a) && $a =~ /^\d{3,}$/;
    }
    return undef;
}

sub _pid_alive {
    my ($pid) = @_;
    return 0 unless $pid && $pid > 0;
    return kill(0, $pid) ? 1 : 0;
}

sub _get_pid_starttime {
    my ($pid) = @_;
    my $info = PVE::ProcFSTools::read_proc_pid_stat($pid);
    return undef if !$info;
    my $hz = POSIX::sysconf(POSIX::_SC_CLK_TCK()) || 100;
    my $uptime = (PVE::ProcFSTools::read_proc_uptime())[0];
    return undef if !$uptime;
    return int(time() - $uptime + ($info->{starttime} / $hz));
}

sub _get_child_pids {
    my ($ppid) = @_;
    my @children;
    return @children unless $ppid;
    opendir(my $dh, '/proc') or return @children;
    while (my $entry = readdir($dh)) {
        next unless $entry =~ /^\d+$/;
        my $status = eval { file_get_contents("/proc/$entry/status") } // '';
        if ($status =~ /^PPid:\s*(\d+)/m && int($1) == $ppid) {
            push @children, int($entry);
            push @children, _get_child_pids(int($entry)); # grandchildren (tar | zstd ...)
        }
    }
    closedir($dh);
    return @children;
}

# Guest config path on this node and its type
sub _guest_conf {
    my ($vmid) = @_;
    return undef if !$vmid;
    my $qemu = "/etc/pve/qemu-server/${vmid}.conf";
    my $lxc  = "/etc/pve/lxc/${vmid}.conf";
    return ($qemu, 'qemu') if -f $qemu;
    return ($lxc, 'lxc') if -f $lxc;
    return undef;
}

# Value of the "lock:" property in the guest config (main section only)
sub _guest_lock {
    my ($vmid) = @_;
    my ($conf) = _guest_conf($vmid);
    return undef if !$conf;
    my $content = eval { file_get_contents($conf) } // '';
    $content =~ s/^\[.*//ms; # drop snapshot sections
    return $1 if $content =~ /^lock:\s*(\S+)\s*$/m;
    return undef;
}

# Guests on this node whose config is locked with "lock: backup"
sub _find_backup_locked_guests {
    my @res;
    foreach my $dir ('/etc/pve/qemu-server', '/etc/pve/lxc') {
        opendir(my $dh, $dir) or next;
        while (my $f = readdir($dh)) {
            next unless $f =~ /^(\d+)\.conf$/;
            my $vmid = int($1);
            my $lock = _guest_lock($vmid);
            push @res, $vmid if $lock && $lock eq 'backup';
        }
        closedir($dh);
    }
    return sort { $a <=> $b } @res;
}

sub _cleanup_vzdump_tmp {
    my ($vmid) = @_;
    return unless $vmid;
    my $tmp_dir = '/var/tmp';
    if (opendir(my $dh, $tmp_dir)) {
        while (my $f = readdir($dh)) {
            if ($f =~ /^vzdump-(?:qemu|lxc)-${vmid}-.*\.(tmp|dat|log\.tmp)$/) {
                unlink("$tmp_dir/$f");
            }
        }
        closedir($dh);
    }
}

# Remove a stale "lock: backup" with the regular PVE tools (they take the config lock).
sub _unlock_guest_backup {
    my ($vmid) = @_;
    my (undef, $type) = _guest_conf($vmid);
    return 0 if !$type;
    my $lock = _guest_lock($vmid);
    return 0 if !$lock || $lock ne 'backup';
    my $cmd = $type eq 'qemu' ? 'qm' : 'pct';
    run_command([$cmd, 'unlock', $vmid], timeout => 30);
    return 1;
}

# Ask QEMU to abort a running backup job (killing vzdump alone leaves it running).
sub _qemu_cancel_backup {
    my ($vmid) = @_;
    my (undef, $type) = _guest_conf($vmid);
    return if !$type || $type ne 'qemu';
    eval {
        require PVE::QemuServer::Monitor;
        PVE::QemuServer::Monitor::mon_cmd($vmid, 'backup-cancel');
    };
}

sub _get_guest_info {
    my ($vmid) = @_;
    my ($conf, $type) = _guest_conf($vmid);
    return ('', '') if !$conf;
    my $c = eval { file_get_contents($conf) } // '';
    my $key = $type eq 'qemu' ? 'name' : 'hostname';
    my $name = $c =~ /^\Q$key\E:\s*(.+?)\s*$/m ? $1 : '';
    return ($name, $type);
}

# ---- Firewall helpers ----

sub _get_guest_firewall_info {
    my ($vmid, $type) = @_;

    # Get guest name
    my ($name, $gtype) = _get_guest_info($vmid);
    $gtype ||= $type;

    # Check if firewall is enabled on any network interface
    my $fw_enabled = 0;
    my $conf_path;
    if ($gtype eq 'qemu') {
        $conf_path = "/etc/pve/qemu-server/${vmid}.conf";
    } elsif ($gtype eq 'lxc') {
        $conf_path = "/etc/pve/lxc/${vmid}.conf";
    }

    if ($conf_path && -f $conf_path) {
        my $content = '';
        eval { $content = file_get_contents($conf_path); };
        # Check for firewall=1 in network config lines
        if ($content =~ /firewall=1/) {
            $fw_enabled = 1;
        }
    }

    # Count rules in guest firewall config
    my $rule_count = 0;
    my $policy_in = 'ACCEPT';
    my $fw_file = "/etc/pve/firewall/${vmid}.fw";

    if (-f $fw_file) {
        my $content = '';
        eval { $content = file_get_contents($fw_file); };
        unless ($@) {
            # Count lines in [RULES] section that look like rules
            my $in_rules = 0;
            foreach my $line (split(/\n/, $content)) {
                if ($line =~ /^\[RULES\]/) {
                    $in_rules = 1;
                    next;
                }
                if ($line =~ /^\[/) {
                    $in_rules = 0;
                    next;
                }
                if ($in_rules && $line =~ /^\s*(IN|OUT)\s+(ACCEPT|DROP|REJECT)/) {
                    $rule_count++;
                }

                # Check policy
                if ($line =~ /^\s*policy_in:\s*(\S+)/i) {
                    $policy_in = uc($1);
                }
            }
        }
    }

    return {
        vmid             => $vmid,
        name             => $name || '',
        type             => $gtype || $type,
        firewall_enabled => $fw_enabled ? 1 : 0,
        rule_count       => $rule_count,
        policy_in        => $policy_in,
    };
}

1;
