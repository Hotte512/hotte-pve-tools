package PVE::API2::HomelabTools;

use strict;
use warnings;

use PVE::RESTHandler;
use PVE::JSONSchema qw(get_standard_option);
use PVE::Storage;
use PVE::Tools qw(file_get_contents);
use PVE::RPCEnvironment;
use PVE::INotify;
use PVE::Cluster;
use PVE::ProcFSTools;
use PVE::Certificate;
use PVE::Exception;
use POSIX qw(strftime);
use File::Path ();
use File::Temp ();
use Digest::SHA ();
use Scalar::Util qw(tainted);
use Socket qw(inet_pton AF_INET AF_INET6);
use JSON;
use Encode ();

use base qw(PVE::RESTHandler);

# ============================================================
# Taint mode (pvedaemon/pveproxy run with 'perl -T')
#
# Data read from files (JSON configs, /proc, ...), readdir() results and %ENV is
# tainted; exec/system/kill/unlink/mkdir/rename/open-for-write then die with
# "Insecure dependency". API parameters (validated + untainted by PVE::RESTHandler),
# command output, vmlist, storage and guest configs are clean. pvesh does NOT run
# with -T and therefore never shows these errors - test through the HTTPS API.
#
# Rule: untaint every tainted value that reaches such a sink with a strict regex
# (_untaint_re / _untaint_vmid / _untaint_int), never with a catch-all (.*).
# ============================================================

# Untaint $value if it matches the whole $re (no capture group needed); dies otherwise.
sub _untaint_re {
    my ($value, $re, $what) = @_;
    die "Missing $what.\n" if !defined($value);
    return $1 if $value =~ /^($re)\z/s;
    die "Invalid $what.\n";
}

sub _untaint_vmid {
    my ($value) = @_;
    return int(_untaint_re($value, qr/[1-9][0-9]{2,8}/, 'VMID'));
}

sub _untaint_int {
    my ($value, $what, $min, $max) = @_;
    my $n = int(_untaint_re($value, qr/[0-9]{1,10}/, $what));
    die "Invalid $what.\n" if $n < $min || $n > $max;
    return $n;
}

# Central safety net: all command arguments of this module go through here. Tainted
# arguments (config values, ...) are only passed on if they contain no shell/special
# characters (arguments are never interpreted by a shell, this is defense in depth).
# Clean (constant / validated) arguments are untouched.
my $RUN_ARG_RE = qr{[A-Za-z0-9 _.,:@%+=~*?!#\[\]/&-]*};

sub run_command {
    my ($cmd, %param) = @_;
    if (ref($cmd) eq 'ARRAY') {
        my @args = @$cmd;
        for my $i (0 .. $#args) {
            next if !defined($args[$i]) || !tainted($args[$i]);
            $args[$i] = _untaint_re($args[$i], $RUN_ARG_RE,
                "argument " . ($i + 1) . " for '$cmd->[0]' (unsafe characters in a value read from a file)");
        }
        $cmd = \@args;
    }
    return PVE::Tools::run_command($cmd, %param);
}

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
            { subdir => 'proxy-access-protection' },
            { subdir => 'proxy-route-access' },
            { subdir => 'proxy-route' },
            { subdir => 'proxy-create-lxc' },
            { subdir => 'proxy-network' },
            { subdir => 'proxy-forward' },
            { subdir => 'proxy-pve-route' },
            { subdir => 'host-backup-status' },
            { subdir => 'host-backup-config' },
            { subdir => 'host-backup-test' },
            { subdir => 'host-backup-fingerprint' },
            { subdir => 'host-backup-pbs-storages' },
            { subdir => 'host-backup-run' },
            { subdir => 'host-backup-snapshots' },
            { subdir => 'host-backup-restore' },
            { subdir => 'host-backup-key' },
            { subdir => 'nat-status' },
            { subdir => 'nat-forward' },
            { subdir => 'nat-onetoone' },
            { subdir => 'nat-route' },
            { subdir => 'nat-masquerade' },
            { subdir => 'nat-options' },
            { subdir => 'my-addresses' },
            { subdir => 'login-protection' },
            { subdir => 'login-protection-install' },
            { subdir => 'login-protection-unban' },
            { subdir => 'ip-overview' },
            { subdir => 'disk-health' },
            { subdir => 'certificates' },
            { subdir => 'safe-pending' },
            { subdir => 'safe-begin' },
            { subdir => 'safe-arm' },
            { subdir => 'safe-confirm' },
            { subdir => 'safe-revert' },
            { subdir => 'plugin-update' },
            { subdir => 'plugin-update-channel' },
            { subdir => 'plugin-docs' },
            { subdir => 'community-scripts' },
            { subdir => 'community-scripts-details' },
            { subdir => 'cron-jobs' },
            { subdir => 'cron-job' },
            { subdir => 'dns-aliases' },
            { subdir => 'dns-alias' },
            { subdir => 'dns-alias-run' },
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
    proxyto   => 'node',
    path      => 'storage-status',
    method    => 'GET',
    # root: the reachability check of a broken storage reads the CIFS password (/etc/pve/priv/storage)
    protected => 1,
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
                mounted    => { type => 'boolean', optional => 1, description => 'Currently mounted (nfs/cifs only)' },
                stale      => { type => 'boolean', optional => 1, description => 'Mount appears stale/hung (nfs/cifs only)' },
                reconnect  => { type => 'boolean', description => 'Reconnect is supported (nfs/cifs)' },
                guests     => { type => 'array', items => { type => 'object' },
                    description => 'Guests with something on this storage: [{ vmid, node, type, name, template, uses[] }] (only guests the user may audit).' },
                guests_hidden => { type => 'integer', optional => 1, description => 'Guests on the storage the user may not see.' },
                backup_jobs => { type => 'array', items => { type => 'object' },
                    description => 'Backup jobs with this storage as target: [{ id, enabled, schedule, comment }].' },
                enabled    => { type => 'boolean', description => 'Enabled in config' },
                problem    => { type => 'string', optional => 1,
                    description => 'Why the share is not usable (only checked if not mounted or stale).' },
            },
        },
    },
    code => sub {
        my ($param) = @_;

        my $cfg = PVE::Storage::config();
        my $result = [];
        my $rpcenv = PVE::RPCEnvironment::get();
        my $authuser = $rpcenv->get_user();
        # only from configs (pmxcfs), never from the storage itself: safe with hung mounts
        my $usage = eval { _storage_guest_usage($cfg) } // {};
        warn "homelab-tools: reading guest configs failed: $@" if $@;
        my $jobs = eval { _storage_backup_jobs() } // {};
        warn "homelab-tools: reading jobs.cfg failed: $@" if $@;

        foreach my $sid (sort keys %{$cfg->{ids}}) {
            my $scfg = $cfg->{ids}->{$sid};
            my $type = $scfg->{type};
            next unless _storage_is_network($scfg);
            # like PVE: a storage restricted to other nodes is not used (and not mounted) here
            next if !_storage_on_node($scfg, PVE::INotify::nodename());

            my (@guests, $hidden);
            foreach my $g (@{ $usage->{$sid} // [] }) {
                if ($rpcenv->check($authuser, "/vms/$g->{vmid}", ['VM.Audit'], 1)) {
                    push @guests, $g;
                } else {
                    $hidden++;
                }
            }
            my %common = (
                guests      => \@guests,
                ($hidden ? (guests_hidden => $hidden) : ()),
                backup_jobs => $jobs->{$sid} // [],
            );

            if ($type !~ /^(nfs|cifs)$/) {
                my $server = $scfg->{server} // $scfg->{portal} // $scfg->{monhost} // '';
                my $share = $scfg->{target} // $scfg->{export} // $scfg->{share} // $scfg->{datastore}
                    // $scfg->{pool} // $scfg->{vgname} // '';
                # LVM on iSCSI: the portal of the base storage, and which storage it sits on
                if ($type eq 'lvm' && ($scfg->{base} // '') =~ /^([^:]+):/ && $cfg->{ids}->{$1}) {
                    my $base = $1;
                    $server = $cfg->{ids}->{$base}->{portal} // $cfg->{ids}->{$base}->{server} // $server;
                    $share .= " (on $base)";
                }
                push @$result, {
                    storage   => $sid,
                    type      => $type,
                    server    => $server,
                    share     => $share,
                    mountpoint => $scfg->{path} // '',
                    enabled   => $scfg->{disable} ? 0 : 1,
                    reconnect => 0,
                    %common,
                };
                next;
            }

            my $mountpoint = _storage_mountpoint($cfg, $sid);
            my $server     = $scfg->{server}  // '';
            my $share      = $scfg->{share}   // $scfg->{export} // '';
            my $enabled    = !$scfg->{disable};
            my $mounted    = _is_mounted($mountpoint);
            my $stale      = $mounted ? _is_stale($mountpoint) : 0;

            my $problem;
            if ($enabled && (!$mounted || $stale)) {
                $problem = _storage_probe($sid, $scfg);
            }
            push @$result, {
                storage    => $sid,
                type       => $type,
                server     => $server,
                share      => $share,
                mountpoint => $mountpoint,
                mounted    => $mounted ? 1 : 0,
                stale      => $stale ? 1 : 0,
                enabled    => $enabled ? 1 : 0,
                reconnect  => 1,
                (defined($problem) ? (problem => $problem) : ()),
                %common,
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
    proxyto   => 'node',
    path      => 'storage-reconnect',
    method    => 'POST',
    description => 'Reconnect (unmount + remount) a network storage.',
    protected  => 1,
    permissions => {
        check => ['perm', '/storage/{storage}', ['Datastore.Allocate']],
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

        die "Storage '$sid' is disabled. Enable it first (Datacenter > Storage).\n" if $scfg->{disable};
        die "Storage '$sid' is not used on node '$param->{node}' (restricted to other nodes).\n"
            if !_storage_on_node($scfg, PVE::INotify::nodename());

        my $mountpoint = _storage_mountpoint($cfg, $sid);

        if (!$force && _storage_has_active_backups($sid)) {
            return {
                success => 0,
                message => "Storage '$sid' has active backups. Use 'force' to override.",
            };
        }

        # Check the share first: if the server does not offer it, unmounting only makes it worse
        # (a CIFS/NFS mount reconnects by itself once the server is back, a missing mount does not).
        if (my $problem = _storage_probe($sid, $scfg)) {
            return {
                success => 0,
                message => "Storage '$sid' not reconnected: $problem. Nothing was unmounted.",
            };
        }

        # Lazy unmount (handles stale mounts). Errors are reported, "not mounted" is fine.
        my $umount_err = '';
        eval {
            run_command(['umount', '-l', $mountpoint], timeout => 15,
                outfunc => sub {}, errfunc => sub { $umount_err .= "$_[0] "; });
        };
        if (my $e = $@) {
            $umount_err = $e if $umount_err eq '';
            $umount_err =~ s/\s+$//;
            return { success => 0, message => "Could not unmount $mountpoint: $umount_err" }
                if _is_mounted($mountpoint);
        }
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
                message => _is_mounted($mountpoint)
                    ? "Storage '$sid' is mounted again, but the mount does not respond. Check server connectivity."
                    : "Storage '$sid' is not mounted after the reconnect. Check server connectivity.",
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
    proxyto   => 'node',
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
    proxyto   => 'node',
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
            cleaned_files => {
                type        => 'array',
                optional    => 1,
                description => 'Leftover vzdump temp files/directories removed by "kill".',
                items       => { type => 'string' },
            },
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
            # Only a vzdump task that PVE lists as active, and only if its PID really is a
            # vzdump process: a hand-made UPID must never make us kill another process.
            die "UPID is not an active vzdump task on this node.\n"
                if !grep { ($_->{upid} // '') eq $upid } @{ _get_active_vzdump_tasks($param->{node}) };
            my $pid = $task->{pid};
            if (PVE::ProcFSTools::check_process_running($pid, $task->{pstart})) {
                die "Process $pid is not a vzdump process.\n" if !_is_vzdump_argv(_read_cmdline($pid));
                push @pids, $pid;
            }
        } elsif ($vmid) {
            @pids = _find_vzdump_pids($vmid);
        }

        # Removing a guest lock: like PVE, require the right to change that guest's options.
        if ($vmid && $action ne 'stop') {
            my $rpcenv = PVE::RPCEnvironment::get();
            $rpcenv->check($rpcenv->get_user(), "/vms/$vmid", ['VM.Config.Options']);
        }

        my @killed_pids;
        my @cleaned_locks;
        my @cleaned_files;
        my @notes;

        # What vzdump was doing (storage/tmpdir/guests) must be read BEFORE it is killed.
        my $tmp_ctx = $action eq 'kill' ? _vzdump_tmp_context($task, \@pids, $vmid, $upid) : undef;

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

            # give the kernel a moment to reap the killed processes
            for (1 .. 5) {
                last if !grep { _pid_alive($_) } @killed_pids;
                select(undef, undef, undef, 0.4);
            }

            if ($vmid) {
                _qemu_cancel_backup($vmid);
                push @cleaned_locks, "$vmid (lock: backup)" if eval { _unlock_guest_backup($vmid) };
            }

            # Temp files: also for multi-guest jobs (no VMID in the UPID).
            my ($files, $note) = _cleanup_vzdump_tmp($tmp_ctx, \@killed_pids);
            push @cleaned_files, @$files;
            push @notes, $note if $note;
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
        push @msg_parts, "Removed " . scalar(@cleaned_files) . " leftover temp file(s)/dir(s)" if @cleaned_files;
        push @msg_parts, @notes;

        my $message = @msg_parts
            ? join('. ', @msg_parts) . '.'
            : 'No processes killed and no locks found to clean.';

        return {
            success       => (@killed_pids || @cleaned_locks || @cleaned_files) ? 1 : 0,
            message       => $message,
            killed_pids   => join(',', @killed_pids),
            cleaned_locks => join(',', @cleaned_locks),
            cleaned_files => \@cleaned_files,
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
    proxyto   => 'node',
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
                single_text => 'Not needed on single node - can be disabled to reduce overhead',
                cluster_rec => 'keep',
                cluster_text => 'Required for HA resource management',
            },
            {
                name => 'pve-ha-lrm',
                single_rec => 'disable',
                single_text => 'Not needed on single node - can be disabled to reduce overhead',
                cluster_rec => 'keep',
                cluster_text => 'Required for local HA resource management',
            },
            {
                name => 'pve-firewall',
                single_rec => 'optional',
                single_text => 'Optional - disable if using external firewall',
                cluster_rec => 'optional',
                cluster_text => 'Optional - disable if using external firewall',
            },
            {
                name => 'spiceproxy',
                single_rec => 'optional',
                single_text => 'Only needed for SPICE console - disable if using noVNC only',
                cluster_rec => 'optional',
                cluster_text => 'Only needed for SPICE console - disable if using noVNC only',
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
    proxyto   => 'node',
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
# MODULE: Reverse Proxy Manager (NPMplus - Hotte in an LXC)
# ################################################################

my $PROXY_CONFIG_DIR = '/etc/pve/homelab-tools';
my $PROXY_CONFIG_FILE = "$PROXY_CONFIG_DIR/npmplus.json";        # { ctid, port } cluster-wide instance
my $PROXY_NODE_DIR = "$PROXY_CONFIG_DIR/npmplus";                  # <node>.json: own instance of a node
my $PROXY_PRIV_DIR = '/etc/pve/priv/homelab-tools';               # root only
my $PROXY_CRED_FILE = "$PROXY_PRIV_DIR/npmplus-credentials.json"; # { email, password } of the cluster-wide one

# Node the current proxy request is about (the {node} of the API path, i.e. the node selected in the
# GUI, also after the request was forwarded to the node of the CT). It selects the NPMplus instance:
# the node's own one if it has one, else the cluster-wide one. Set with 'local' in every proxy endpoint.
our $PROXY_NODE;
my $PROXY_LOCK_DOMAIN = 'homelab-tools';

# Installer of NPMplus - Hotte, pinned to a reviewed commit so no unreviewed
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

# Some actions effectively grant root on the host: run code from the internet as root, send
# host files to a server of the caller's choice, hand out or redirect stored secrets. PVE
# privileges such as Sys.Modify are not meant to give that, so only root@pam may do them
# (API tokens are never root@pam).
sub _require_root_pam {
    my ($what) = @_;
    my $user = PVE::RPCEnvironment::get()->get_user() // '';
    # HTTP 403 like PVE's own permission checks (a plain die would be a 500)
    die PVE::Exception->new("Only root\@pam may $what.\n", code => 403) if $user ne 'root@pam';
}

# ---- Proxy helpers ----

# Random password from /dev/urandom; letters and digits without look-alikes (0 O 1 l I).
sub _random_password {
    my ($len) = @_;
    my @chars = grep { !/[0O1lI]/ } ('A' .. 'Z', 'a' .. 'z', '0' .. '9');
    open(my $fh, '<', '/dev/urandom') or die "cannot read /dev/urandom: $!\n";
    my $pw = '';
    while (length($pw) < $len) {
        read($fh, my $buf, 64) == 64 or die "short read from /dev/urandom\n";
        foreach my $byte (unpack('C*', $buf)) {
            next if $byte >= 256 - (256 % scalar(@chars)); # no modulo bias
            $pw .= $chars[$byte % scalar(@chars)];
            last if length($pw) >= $len;
        }
    }
    close($fh);
    return $pw;
}

# "IP or password" addresses for an access list: IPv4/IPv6 with optional prefix, no /0 (that would
# let everybody in without password), at most 32 entries.
sub _proxy_parse_allow {
    my ($text) = @_;
    my (@out, %seen);
    foreach my $item (split(/[\s,;]+/, $text // '')) {
        next if $item eq '';
        my ($ip, $len) = $item =~ m!^([0-9A-Fa-f:.]+)(?:/([0-9]{1,3}))?$!
            or die "Invalid address '$item' (IPv4/IPv6, optional /prefix).\n";
        my $v6 = $ip =~ /:/;
        die "Invalid address '$item'.\n" if !inet_pton($v6 ? AF_INET6 : AF_INET, $ip);
        if (defined($len)) {
            die "Invalid prefix in '$item'.\n" if $len > ($v6 ? 128 : 32);
            die "'$item' matches every address and is not allowed here.\n" if $len == 0;
        }
        my $norm = defined($len) ? "$ip/$len" : $ip;
        push @out, $norm if !$seen{lc($norm)}++;
    }
    die "Too many addresses (at most 32).\n" if @out > 32;
    return \@out;
}

sub _proxy_read_json {
    my ($file) = @_;
    return {} if !-f $file;
    my $cfg = eval { decode_json(file_get_contents($file)) };
    return (ref($cfg) eq 'HASH') ? $cfg : {};
}

# Node name for the instance lookup ('localhost' = this node), untainted; undef if invalid.
sub _proxy_node_name {
    my ($n) = @_;
    $n = PVE::INotify::nodename() if !defined($n) || $n eq '' || $n eq 'localhost';
    my ($c) = "$n" =~ /^([a-zA-Z0-9](?:[a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?)$/;
    return $c;
}

# CT ID of a config hash. The values come from a JSON file and are therefore tainted: untaint via capture.
sub _proxy_cfg_ctid {
    my ($cfg) = @_;
    my ($id) = ("" . ($cfg->{ctid} // '')) =~ /^([0-9]+)$/;
    return $id ? int($id) : undef;
}

# Which NPMplus instance a request uses: { scope => node|cluster, node, file, cred }.
#   $which undef:     the one that serves $PROXY_NODE (its own if it has one, else the cluster-wide one)
#   $which 'node':    the own instance of $PROXY_NODE (may not be configured yet)
#   $which 'cluster': the cluster-wide instance
sub _proxy_scope {
    my ($which) = @_;
    $which //= '';
    my $node = _proxy_node_name($PROXY_NODE);
    my $own = $node ? {
        scope => 'node', node => $node,
        file => "$PROXY_NODE_DIR/$node.json", cred => "$PROXY_PRIV_DIR/npmplus-credentials-$node.json",
    } : undef;
    if ($which eq 'node') {
        die "Invalid node name.\n" if !$own;
        return $own;
    }
    my $cluster = { scope => 'cluster', node => $node // '', file => $PROXY_CONFIG_FILE, cred => $PROXY_CRED_FILE };
    return $cluster if $which eq 'cluster';
    return ($own && _proxy_cfg_ctid(_proxy_read_json($own->{file}))) ? $own : $cluster;
}

sub _proxy_get_config {
    my ($sc) = @_;
    return _proxy_read_json(($sc // _proxy_scope())->{file});
}

sub _proxy_save_config {
    my ($cfg, $sc) = @_;
    $sc //= _proxy_scope();
    my $old_ctid = _proxy_get_config($sc)->{ctid} // '';
    PVE::Cluster::cfs_lock_domain($PROXY_LOCK_DOMAIN, 10, sub {
        mkdir($PROXY_CONFIG_DIR, 0755) if !-d $PROXY_CONFIG_DIR;
        mkdir($PROXY_NODE_DIR, 0755) if $sc->{scope} eq 'node' && !-d $PROXY_NODE_DIR;
        PVE::Tools::file_set_contents($sc->{file}, JSON->new->canonical->pretty->encode($cfg));
    });
    die $@ if $@;
    # The stored NPMplus login belongs to the old container: never send it into another one.
    if ("$old_ctid" ne ($cfg->{ctid} // '') && -f $sc->{cred}) {
        unlink($sc->{cred}) or warn "homelab-tools: cannot remove $sc->{cred}: $!\n";
    }
}

# Drop the own instance of a node (config + login); the node then uses the cluster-wide one.
# The container itself is not touched.
sub _proxy_remove_node_instance {
    my $sc = _proxy_scope('node');
    PVE::Cluster::cfs_lock_domain($PROXY_LOCK_DOMAIN, 10, sub {
        if (-f $sc->{file}) { unlink($sc->{file}) or die "cannot remove $sc->{file}: $!\n"; }
    });
    die $@ if $@;
    if (-f $sc->{cred}) { unlink($sc->{cred}) or warn "homelab-tools: cannot remove $sc->{cred}: $!\n"; }
}

# All configured instances: [{ scope, node ('' for cluster-wide), ctid, cfg }].
sub _proxy_instances {
    my @list;
    my $c = _proxy_read_json($PROXY_CONFIG_FILE);
    if (my $id = _proxy_cfg_ctid($c)) {
        push @list, { scope => 'cluster', node => '', ctid => $id, cfg => $c };
    }
    if (opendir(my $dh, $PROXY_NODE_DIR)) {
        foreach my $f (sort readdir($dh)) {
            my ($n) = $f =~ /^([a-zA-Z0-9](?:[a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?)\.json$/ or next;
            my $nc = _proxy_read_json("$PROXY_NODE_DIR/$n.json");
            my $id = _proxy_cfg_ctid($nc) or next;
            push @list, { scope => 'node', node => $n, ctid => $id, cfg => $nc };
        }
        closedir($dh);
    }
    return \@list;
}

sub _proxy_get_ctid {
    return _proxy_cfg_ctid(_proxy_get_config());
}

sub _proxy_port {
    my $port = _proxy_get_config()->{port};
    return 81 if !$port;
    my ($p) = "$port" =~ /^([0-9]{1,5})$/;
    return ($p && $p <= 65535) ? int($p) : 81;
}

sub _proxy_get_credentials {
    my $file = _proxy_scope()->{cred};
    return undef if !-f $file;
    my $c = eval { decode_json(file_get_contents($file)) };
    return (ref($c) eq 'HASH' && $c->{email} && defined($c->{password})) ? $c : undef;
}

sub _proxy_save_credentials {
    my ($email, $password) = @_;
    mkdir($PROXY_PRIV_DIR, 0700) if !-d $PROXY_PRIV_DIR;
    PVE::Tools::file_set_contents(_proxy_scope()->{cred},
        encode_json({ email => $email, password => $password }), 0600);
}

# The status helpers never hide failures: they warn (-> journal of pvedaemon) and, if
# given an array ref, append the reason so proxy-status can show it in the GUI.
sub _proxy_problem {
    my ($errs, $msg) = @_;
    $msg =~ s/\s+$//;
    warn "homelab-tools: $msg\n";
    push @$errs, $msg if ref($errs) eq 'ARRAY';
}

sub _proxy_ct_running {
    my ($ctid, $errs) = @_;
    return 0 unless $ctid;
    my ($out, $err) = ('', '');
    eval {
        run_command(['pct', 'status', $ctid],
            outfunc => sub { $out .= $_[0]; }, errfunc => sub { $err .= "$_[0]\n"; },
            noerr => 1, timeout => 5);
    };
    $err =~ s/\s+$//;
    if (my $e = $@) {
        _proxy_problem($errs, "pct status $ctid failed: $e");
        return 0;
    }
    if ($out !~ /status:\s*(\w+)/) {
        _proxy_problem($errs, "pct status $ctid gave no status" . (length($err) ? ": $err" : '.'));
        return 0;
    }
    return $1 eq 'running' ? 1 : 0;
}

# Live IPv4 lookup inside the CT: of interface $dev, without $dev eth0 if it has one,
# otherwise the first global IPv4 address.
sub _proxy_ct_live_ip {
    my ($ctid, $errs, $dev) = @_;
    my ($ip, $err) = ('', '');
    my @cmd = ('pct', 'exec', $ctid, '--', 'sh', '-c');
    if (defined($dev) && $dev =~ /^[A-Za-z0-9_.\-]{1,15}$/) {
        push @cmd, q{ip -4 -o addr show dev "$1" scope global 2>/dev/null | awk '{ sub(/\/.*/, "", $4); print $4; exit }'}, 'sh', $dev;
    } else {
        push @cmd, q{ip -4 -o addr show scope global 2>/dev/null | awk '{ sub(/\/.*/, "", $4); if ($2 == "eth0") { e = $4; exit } if (f == "") f = $4 } END { print (e != "" ? e : f) }'};
    }
    eval {
        run_command(\@cmd, outfunc => sub { $ip .= $_[0]; }, errfunc => sub { $err .= "$_[0]\n"; },
            noerr => 1, timeout => 10);
    };
    $err =~ s/\s+$//;
    if (my $e = $@) {
        _proxy_problem($errs, "reading the IP of CT $ctid failed: $e");
        return '';
    }
    $ip =~ s/\s+$//;
    return $1 if $ip =~ /^(\d{1,3}(?:\.\d{1,3}){3})$/;
    _proxy_problem($errs, "CT $ctid reports no IPv4 address" . (defined($dev) ? " on $dev" : '') . (length($err) ? ": $err" : '.'));
    return '';
}

# "name=eth0,bridge=vmbr1,ip=172.10.10.2/24,..." (netN value of a guest config) -> hash
sub _parse_netdev {
    my ($str) = @_;
    my %h;
    foreach my $kv (split(/,/, $str // '')) {
        $h{$1} = $2 if $kv =~ /^([A-Za-z0-9_]+)=(.*)$/;
    }
    return \%h;
}

# Bridges of this host that carry an IPv4 address: name => { ips, ports, default_route }.
# ports = number of non-guest ports (physical NICs, VLAN/bond devices). A bridge without
# ports (bridge-ports none) is a private bridge for NAT'ed guests.
sub _host_bridges {
    my $res = {};
    foreach my $i (@{ _host_ipv4_ifaces() }) {
        my $br = $i->{name};
        next if !-d "/sys/class/net/$br/bridge";
        my $ports = 0;
        if (opendir(my $dh, "/sys/class/net/$br/brif")) {
            $ports = grep { $_ !~ /^(?:\.|tap|veth|fwpr|fwln|fwbr)/ } readdir($dh);
            closedir($dh);
        }
        $res->{$br} = { ips => $i->{ips}, ports => $ports, default_route => $i->{default_route} };
    }
    return $res;
}

sub _ip2int {
    my @o = split(/\./, $_[0]);
    return ($o[0] << 24) | ($o[1] << 16) | ($o[2] << 8) | $o[3];
}

sub _int2ip {
    my $n = shift;
    return join('.', ($n >> 24) & 255, ($n >> 16) & 255, ($n >> 8) & 255, $n & 255);
}

# ("a.b.c.d/len") -> (network address as int, netmask as int)
sub _cidr_net {
    my ($cidr) = @_;
    my ($a, $len) = split('/', $cidr, 2);
    $len //= 32;
    my $mask = $len == 0 ? 0 : (0xFFFFFFFF << (32 - $len)) & 0xFFFFFFFF;
    return (_ip2int($a) & $mask, $mask);
}

sub _ip_in_net {
    my ($ip, $cidr) = @_;
    my ($net, $mask) = _cidr_net($cidr);
    return (_ip2int($ip) & $mask) == $net ? 1 : 0;
}

# All IPv4 addresses that are taken: host interfaces plus every static ip= of the LXC and
# QEMU configs (netN / cloud-init ipconfigN) of all cluster nodes. DHCP leases are unknown.
sub _used_ipv4 {
    my %used;
    foreach my $i (@{ _host_ipv4_ifaces() }) {
        $used{ (split('/', $_))[0] } = 1 foreach @{ $i->{ips} };
    }
    foreach my $f (glob('/etc/pve/nodes/*/lxc/*.conf'), glob('/etc/pve/nodes/*/qemu-server/*.conf')) {
        my $txt = eval { file_get_contents($f) };
        next if !defined($txt);
        foreach my $line (split(/\n/, $txt)) {
            last if $line =~ /^\[/; # snapshot / pending sections
            $used{$1} = 1 if $line =~ /^(?:net|ipconfig)\d+:.*?\bip=(\d{1,3}(?:\.\d{1,3}){3})/;
        }
    }
    return \%used;
}

# Next free address in the subnet of the bridge address ("172.10.10.1/24"), starting after
# the bridge address. Returns "a.b.c.d/len" or undef.
sub _suggest_free_ip {
    my ($bridge_cidr) = @_;
    my ($addr, $len) = split('/', $bridge_cidr, 2);
    return undef if !defined($len) || $len > 30;
    my ($net, $mask) = _cidr_net($bridge_cidr);
    my $bcast = $net | (~$mask & 0xFFFFFFFF);
    my $used = _used_ipv4();
    my $start = _ip2int($addr) + 1;
    for (my $c = $start; $c < $bcast && $c < $start + 4096; $c++) {
        return _int2ip($c) . "/$len" if !$used->{ _int2ip($c) };
    }
    return undef;
}

# Does a masquerade rule of the node cover this address? (private guests need internet)
sub _has_masquerade_for {
    my ($node, $ip) = @_;
    foreach my $m (@{ _nat_get_config($node)->{masquerade} }) {
        return 1 if eval { _ip_in_net($ip, $m->{source}) };
    }
    return 0;
}

# IPs of the NPMplus container from its config (netN bridge/ip) with a live lookup as
# fallback: { ip, lan_ip, private_ip, private_bridge }. A NIC on a private bridge (no
# physical ports, or the bridge chosen at setup) gives private_ip; `ip` (the one to forward
# to) is the private IP if there is one, else the LAN IP.
sub _proxy_ct_ips {
    my ($ctid, $errs, $cfg) = @_;
    my $res = { ip => '', lan_ip => '', private_ip => '', private_bridge => '' };
    my $bridges = _host_bridges();
    my $stored_pb = ($cfg // _proxy_get_config())->{private_bridge} // '';

    my ($conf, $err) = ('', '');
    eval {
        run_command(['pct', 'config', $ctid], outfunc => sub { $conf .= "$_[0]\n"; },
            errfunc => sub { $err .= "$_[0]\n"; }, noerr => 1, timeout => 10);
    };
    if (my $e = $@) {
        _proxy_problem($errs, "pct config $ctid failed: $e");
    }

    my @nics;
    foreach my $line (split(/\n/, $conf)) {
        last if $line =~ /^\[/;
        next if $line !~ /^net(\d+):\s*(.+)$/;
        my ($idx, $val) = ($1, $2);
        my $n = _parse_netdev($val);
        $n->{idx} = $idx;
        push @nics, $n;
    }
    my $nic_ip = sub {
        my ($n) = @_;
        return $1 if ($n->{ip} // '') =~ /^(\d{1,3}(?:\.\d{1,3}){3})\/\d{1,2}$/;
        return _proxy_ct_live_ip($ctid, $errs, $n->{name} // 'eth0'); # dhcp
    };

    my (@priv, @lan);
    foreach my $n (sort { $a->{idx} <=> $b->{idx} } @nics) {
        my $br = $n->{bridge} // '';
        my $is_priv = ($bridges->{$br} && !$bridges->{$br}->{ports}) || ($stored_pb ne '' && $br eq $stored_pb);
        push @{ $is_priv ? \@priv : \@lan }, $n;
    }
    if (@priv) {
        $res->{private_ip} = $nic_ip->($priv[0]);
        $res->{private_bridge} = $priv[0]->{bridge} // '' if $res->{private_ip} ne '';
    }
    if (@lan) {
        my ($eth0) = grep { ($_->{name} // '') eq 'eth0' } @lan;
        $res->{lan_ip} = $nic_ip->($eth0 // $lan[0]);
    } elsif (!@priv) {
        # config not readable / no NIC found: old behaviour
        $res->{lan_ip} = _proxy_ct_live_ip($ctid, $errs);
    }
    $res->{ip} = $res->{private_ip} ne '' ? $res->{private_ip} : $res->{lan_ip};
    return $res;
}

# Forward state for proxy-status (never dies: problems end up in the status error).
sub _proxy_forward_state {
    my ($to_ip, $errs) = @_;
    my $iface = eval { _proxy_default_iface() };
    return { state => 'unavailable', reason => 'This node has no default route interface.' } if !$iface;
    return { state => 'unavailable', iface => $iface, reason => 'The CT has no IPv4 address.' } if !$to_ip;
    my $plan = eval { _proxy_forward_plan(_nat_get_config(PVE::INotify::nodename()), $iface, $to_ip) };
    if (my $e = $@) {
        _proxy_problem($errs, "reading the port forwards failed: $e");
        return { state => 'unavailable', iface => $iface, to_ip => $to_ip, reason => 'Cannot read the NAT config.' };
    }
    my $external = eval { _nat_external_overlaps($iface, [{ proto => 'tcp', dport => '80' }, { proto => 'tcp', dport => '443' }]) } // [];
    return { state => $plan->{state}, iface => $iface, to_ip => $to_ip, conflicts => $plan->{conflicts}, external => $external };
}

# Interface that carries the default route of this host (incoming side of the forwards).
sub _proxy_default_iface {
    foreach my $i (@{ _host_ipv4_ifaces() }) {
        return $i->{name} if $i->{default_route};
    }
    return undef;
}

# State of the tcp 80/443 forwards on $iface against the NAT config:
#   active   both ports forward to $to_ip
#   missing  nothing in the way (some or all ports not forwarded yet)
#   conflict at least one of the ports already forwards somewhere else
# Forwards with the right target that are disabled are 'stale' (re-created on apply).
sub _proxy_forward_plan {
    my ($cfg, $iface, $to_ip) = @_;
    my (%have, @conflicts, @stale);
    foreach my $f (@{ $cfg->{forwards} }) {
        next if ($f->{iface} // '') ne $iface;
        next if ($f->{dport} // '') !~ /^(?:80|443)$/;
        next if $f->{proto} ne 'tcp' && $f->{proto} ne 'both';
        if (($f->{to_ip} // '') eq $to_ip && (!$f->{to_port} || $f->{to_port} eq $f->{dport})) {
            if (defined($f->{enabled}) && !$f->{enabled}) { push @stale, $f; }
            else { $have{ $f->{dport} } = 1; }
        } else {
            push @conflicts, $f;
        }
    }
    my $state = @conflicts ? 'conflict' : ($have{80} && $have{443}) ? 'active' : 'missing';
    return {
        iface => $iface, to_ip => $to_ip, state => $state, have => \%have, stale => \@stale,
        conflicts => [map { {
            id => $_->{id}, proto => $_->{proto}, dport => "$_->{dport}", to_ip => "$_->{to_ip}",
            to_port => $_->{to_port} ? "$_->{to_port}" : '',
        } } @conflicts],
    };
}

# Shared internal function (callers may wrap it, e.g. with a safety net): forward tcp
# 80+443 of $iface to $to_ip and enable hairpin NAT, in one NAT lock/apply. Existing
# forwards of 80/443 on $iface that point elsewhere make it die with a list unless
# $replace is set (they are then removed).
sub _proxy_forward_apply {
    my ($node, $iface, $to_ip, $replace, $ctid, $sources) = @_;
    return _nat_update($node, sub { return _proxy_forward_modify(shift, $iface, $to_ip, $replace, $ctid, $sources); });
}

# The change itself on an in-memory NAT config (also used for the preview, nothing is written).
# $sources (optional) restricts 443 only: port 80 stays open for Let's Encrypt (HTTP challenge) and the
# redirect to HTTPS.
# Returns { added, ids (of the new forwards), replaced }.
sub _proxy_forward_modify {
    my ($cfg, $iface, $to_ip, $replace, $ctid, $sources) = @_;
    {
        my $plan = _proxy_forward_plan($cfg, $iface, $to_ip);
        my @c = @{ $plan->{conflicts} };
        my $list = join(', ', map { "$_->{proto}/$_->{dport} -> $_->{to_ip}" . ($_->{to_port} ? ":$_->{to_port}" : '') } @c);
        die "Port 80/443 on $iface already forwards elsewhere: $list. Use replace to overwrite.\n"
            if @c && !$replace;
        # an existing 443 forward is kept as it is: silently dropping the sources would leave it open
        die "The port 443 forward exists already - restrict it in Port Forwarding -> Allowed sources.\n"
            if $sources && @$sources && $plan->{have}->{'443'};

        my %drop = map { $_->{id} => 1 } (@c, @{ $plan->{stale} });
        $cfg->{forwards} = [grep { !$drop{ $_->{id} } } @{ $cfg->{forwards} }] if %drop;

        my @ids;
        foreach my $port ('80', '443') {
            next if $plan->{have}->{$port};
            push @{ $cfg->{forwards} }, {
                id => _nat_next_id($cfg->{forwards}), iface => $iface, proto => 'tcp', dport => $port,
                to_ip => $to_ip, to_port => '', comment => 'NPMplus' . ($ctid ? " (CT $ctid)" : ''), enabled => 1,
                ($port eq '443' && $sources && @$sources ? (sources => $sources) : ()),
            };
            push @ids, $cfg->{forwards}->[-1]->{id};
        }
        $cfg->{options}->{hairpin} = 1;
        return { added => scalar(@ids), ids => \@ids, replaced => \@c };
    }
}

# Unauthenticated health check: GET /api -> { status: "OK", setup: <admin exists> }
sub _proxy_health {
    my ($ctid, $port, $errs) = @_;
    my ($out, $err) = ('', '');
    eval {
        run_command(['pct', 'exec', $ctid, '--', 'curl', '-sk', '--max-time', '5', "https://127.0.0.1:$port/api"],
            outfunc => sub { $out .= $_[0]; }, errfunc => sub { $err .= "$_[0]\n"; },
            noerr => 1, timeout => 15);
    };
    $err =~ s/\s+$//;
    if (my $e = $@) {
        _proxy_problem($errs, "NPMplus health check in CT $ctid failed: $e");
        return undef;
    }
    my $data = eval { decode_json($out) };
    if (ref($data) ne 'HASH' || ($data->{status} // '') ne 'OK') {
        _proxy_problem($errs, "NPMplus did not answer on https://127.0.0.1:$port/api inside CT $ctid"
            . (length($err) ? " ($err)" : length($out) ? ' (unexpected answer).' : '.'));
        return undef;
    }
    return $data;
}

# Call the NPMplus API inside the CT. Returns the decoded JSON (or undef for empty bodies).
sub _npm_api {
    my ($method, $path, $body, $cred_override) = @_;

    my $ctid = _proxy_get_ctid() or die "NPMplus LXC not configured.\n";
    my @run_errs;
    die "LXC CT $ctid is not running" . (@run_errs ? " (@run_errs)" : '') . ".\n"
        if !_proxy_ct_running($ctid, \@run_errs);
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

# Node that runs the NPMplus CT. pct exec only works there, so the proxy
# endpoints are forwarded to it (plugin must be installed on that node too).
sub _proxy_owner_node {
    my $ctid = _proxy_get_ctid() or return undef;
    my $vm = (PVE::Cluster::get_vmlist() // {})->{ids}->{$ctid};
    return ($vm && $vm->{type} eq 'lxc') ? $vm->{node} : undef;
}

my $proxy_proxyto = sub {
    my ($rpcenv, $proxyto, $param) = @_;
    local $PROXY_NODE = $param->{node};
    if (defined(my $ctid = $param->{ctid})) {
        my $vm = (PVE::Cluster::get_vmlist() // {})->{ids}->{$ctid};
        return $vm->{node} if $vm && $vm->{node};
    }
    return _proxy_owner_node() // 'localhost';
};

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
    proxyto_callback => $proxy_proxyto,
    protected => 1, # pct status/exec + /etc/pve/priv need root (pvedaemon)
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
    returns => {
        type => 'object',
        additionalProperties => 1,
        properties => {
            error => {
                type => 'string', optional => 1,
                description => 'Why the container/NPMplus state could not be determined (also logged to the journal).',
            },
            ip => {
                type => 'string', optional => 1,
                description => 'Best address for port forwards: the IP on the private bridge if the CT has a NIC there, else lan_ip.',
            },
            lan_ip => {
                type => 'string', optional => 1,
                description => 'IPv4 of the CT on a non-private (LAN) bridge; empty for a private-only CT.',
            },
            private_ip => {
                type => 'string', optional => 1,
                description => 'IPv4 of the CT on a private bridge (no physical ports); empty if none.',
            },
            private_bridge => {
                type => 'string', optional => 1,
                description => 'Private bridge the CT is attached to.',
            },
            forward => {
                type => 'object', optional => 1, additionalProperties => 1,
                description => 'State of the tcp 80/443 forwards to the CT: { state: active|missing|conflict|unavailable, iface, to_ip, conflicts[] }.',
            },
            scope => {
                type => 'string', optional => 1,
                description => 'Instance that serves this node: node (its own NPMplus), cluster (the cluster-wide one) or empty (none).',
            },
            instances => {
                type => 'array', optional => 1, items => { type => 'object' },
                description => 'All configured NPMplus instances: [{ scope, node, ctid, owner_node }].',
            },
        },
    },
    code => sub {
        my ($param) = @_;
        local $PROXY_NODE = $param->{node};

        my $ctid = _proxy_get_ctid();
        my $port = _proxy_port();
        my @errs;
        my $res = {
            configured      => $ctid ? 1 : 0,
            ctid            => $ctid,
            port            => $port,
            running         => 0,
            npmplus_running => 0,
            admin_setup     => 0,
            credentials_set => _proxy_get_credentials() ? 1 : 0,
            ip              => '',
            lan_ip          => '',
            private_ip      => '',
            private_bridge  => '',
            installer_ref   => $NPMPLUS_INSTALLER_REF,
            owner_node      => _proxy_owner_node() // '',
        };
        # which instance serves this node, and which exist at all
        my $sc = _proxy_scope();
        $res->{scope} = $ctid ? $sc->{scope} : '';
        $res->{scope_node} = $sc->{node};
        $res->{cluster_ctid} = _proxy_cfg_ctid(_proxy_read_json($PROXY_CONFIG_FILE));
        my $vmlist = (PVE::Cluster::get_vmlist() // {})->{ids} // {};
        $res->{instances} = [ map {
            my $owner = ($vmlist->{ $_->{ctid} } // {})->{node} // '';
            { scope => $_->{scope}, node => $_->{node}, ctid => 0 + $_->{ctid}, owner_node => $owner };
        } @{ _proxy_instances() } ];
        return $res if !$ctid;

        $res->{exists} = -f "/etc/pve/lxc/$ctid.conf" ? 1 : 0;
        $res->{running} = _proxy_ct_running($ctid, \@errs);
        if ($res->{running}) {
            my $ips = _proxy_ct_ips($ctid, \@errs);
            $res->{$_} = $ips->{$_} foreach qw(ip lan_ip private_ip private_bridge);
            $res->{forward} = _proxy_forward_state($res->{ip}, \@errs);
            if (my $h = _proxy_health($ctid, $port, \@errs)) {
                $res->{npmplus_running} = 1;
                $res->{admin_setup} = $h->{setup} ? 1 : 0;
            }
        }
        $res->{error} = join(' ', @errs) if @errs;
        return $res;
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-config
# Use an existing NPMplus LXC and/or store the NPMplus login
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_config',
    proxyto_callback => $proxy_proxyto,
    path      => 'proxy-config',
    method    => 'POST',
    description => 'Set the NPMplus LXC (existing container) and/or the NPMplus login used by the plugin.',
    protected  => 1,
    permissions => {
        description => 'Sys.Modify on /. Changing ctid or port: only root\@pam (the stored login is sent into that container).',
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
            scope => {
                type => 'string', enum => ['node', 'cluster'], optional => 1,
                description => 'With ctid/port: set the own NPMplus of this node (node) or the cluster-wide one '
                    . '(cluster, used by all nodes without their own). Default: the instance that serves this node now, '
                    . 'cluster if there is none.',
            },
            'remove-node-instance' => {
                type => 'boolean', optional => 1, default => 0,
                description => 'Forget the own NPMplus of this node (config and login, the CT is not touched); '
                    . 'the node then uses the cluster-wide one. Only root\@pam.',
            },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        local $PROXY_NODE = $param->{node};

        my @done;
        if ($param->{'remove-node-instance'}) {
            _require_root_pam('remove the NPMplus of a node');
            die "Do not combine remove-node-instance with other changes.\n"
                if grep { defined($param->{$_}) } qw(ctid port email password scope);
            my $sc = _proxy_scope('node');
            die "Node $sc->{node} has no own NPMplus.\n" if !-f $sc->{file};
            _proxy_remove_node_instance();
            my $cl = _proxy_cfg_ctid(_proxy_read_json($PROXY_CONFIG_FILE));
            return { success => 1, message => "Node $sc->{node} no longer has its own NPMplus. It now uses "
                . ($cl ? "the cluster-wide one (CT $cl)." : 'none (no cluster-wide NPMplus configured).') };
        }
        if (defined($param->{ctid}) || defined($param->{port})) {
            _require_root_pam('change the NPMplus container or port');
            my $sc = defined($param->{scope}) ? _proxy_scope($param->{scope}) : _proxy_scope();
            my $cfg = _proxy_get_config($sc);
            if (defined(my $ctid = $param->{ctid})) {
                my $vm = (PVE::Cluster::get_vmlist() // {})->{ids}->{$ctid};
                die "CT $ctid does not exist.\n" if !$vm || ($vm->{type} // '') ne 'lxc';
                $cfg->{ctid} = int($ctid);
            }
            die "Set the container (ctid) first.\n" if !$cfg->{ctid};
            $cfg->{port} = int($param->{port}) if defined($param->{port});
            _proxy_save_config($cfg, $sc);
            push @done, "container set to CT $cfg->{ctid} ("
                . ($sc->{scope} eq 'node' ? "own NPMplus of node $sc->{node}" : 'cluster-wide') . ')';
        } elsif (defined($param->{scope})) {
            die "scope is only used together with ctid or port.\n";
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
    proxyto_callback => $proxy_proxyto,
    protected => 1, # pct status/exec + /etc/pve/priv need root (pvedaemon)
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
        local $PROXY_NODE = $param->{node};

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
                access_list_id => (($h->{npmplus_access_list_type} // 'custom') eq 'public' ? 0
                    : (map { ($_->{id} // 0) + 0 } grep { ref($_) eq 'HASH' } @{ $h->{access_lists} // [] })[0] // 0),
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
    proxyto_callback => $proxy_proxyto,
    protected => 1, # pct status/exec + /etc/pve/priv need root (pvedaemon)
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
        my ($param) = @_;
        local $PROXY_NODE = $param->{node};
        my $lists = _npm_api('GET', '/nginx/access-lists?expand=items,clients') // [];
        my $default = _proxy_get_config()->{default_access_list_id} // 0;
        my $res = [];
        foreach my $l (grep { ref($_) eq 'HASH' } @$lists) {
            push @$res, {
                id          => ($l->{id} // 0) + 0,
                name        => $l->{name} // "#$l->{id}",
                default     => ("$default" eq ($l->{id} // '')) ? 1 : 0,
                satisfy_any => $l->{satisfy_any} ? 1 : 0,
                users       => join(', ', map { $_->{username} // () } grep { ref($_) eq 'HASH' } @{ $l->{items} // [] }),
                # "allow" addresses only; the trailing "deny all" of the protection list is implied
                allow       => join(', ', map { $_->{address} // () }
                    grep { ref($_) eq 'HASH' && ($_->{directive} // '') eq 'allow' } @{ $l->{clients} // [] }),
                hosts       => $l->{proxy_host_count} // 0,
            };
        }
        return $res;
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-access-protection
# ============================================================
# Creates (or updates) the access list "Hotte Lab Tools": one user with a password and optional
# addresses that pass without password ("IP or password": satisfy any + allow <ip>... + deny all).
# Without "deny all" nginx would let every address pass under "satisfy any".
__PACKAGE__->register_method({
    name      => 'proxy_access_protection',
    proxyto_callback => $proxy_proxyto,
    path      => 'proxy-access-protection',
    method    => 'POST',
    description => 'Create or update the NPMplus access list used as default protection for new proxy hosts. '
        . 'Returns a generated password once if none was given.',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => {
                type => 'integer', minimum => 1, optional => 1,
                description => 'Existing access list to update (default: the stored default list, else a new one).',
            },
            name => {
                type => 'string', maxLength => 100, optional => 1, default => 'Hotte Lab Tools',
                pattern => '[^\x00-\x1f]+',
            },
            username => {
                type => 'string', pattern => '[A-Za-z0-9._@-]{1,64}', optional => 1, default => 'admin',
            },
            password => {
                type => 'string', minLength => 12, maxLength => 72, optional => 1,
                description => 'New password (12-72 characters). Omitted: generated for a new list, kept for an existing one.',
            },
            'new-password' => {
                type => 'boolean', optional => 1, default => 0,
                description => 'Generate a new password for an existing list.',
            },
            allow => {
                type => 'string', maxLength => 4096, optional => 1, default => '',
                description => 'IPv4/IPv6 addresses or networks (CIDR) that pass without password, comma or space separated. '
                    . 'Empty: password for everybody.',
            },
            default => {
                type => 'boolean', optional => 1, default => 1,
                description => 'Use this list as default for new proxy hosts.',
            },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        local $PROXY_NODE = $param->{node};

        my $allow = _proxy_parse_allow($param->{allow} // '');
        my $username = $param->{username} // 'admin';
        my $name = $param->{name} // 'Hotte Lab Tools';

        my $id = $param->{id};
        if (!$id) {
            # update the stored default list if it still exists in NPMplus
            my $stored = _proxy_get_config()->{default_access_list_id};
            if ($stored && "$stored" =~ /^([0-9]+)$/) {
                my $lists = _npm_api('GET', '/nginx/access-lists') // [];
                $id = int($1) if grep { ref($_) eq 'HASH' && ($_->{id} // 0) == $1 } @$lists;
            }
        }

        my $password = $param->{password};
        my $generated = 0;
        my $user_known = 0;
        if ($id) {
            my $cur = _npm_api('GET', "/nginx/access-lists/$id?expand=items") // {};
            $user_known = grep { ref($_) eq 'HASH' && ($_->{username} // '') eq $username } @{ $cur->{items} // [] };
        }
        # a new list or a new user name needs a password (NPMplus refuses an empty one)
        if (!defined($password) && (!$id || !$user_known || $param->{'new-password'})) {
            $password = _random_password(24);
            $generated = 1;
        }

        my $body = {
            name        => $name,
            satisfy_any => @$allow ? JSON::true : JSON::false,
            pass_auth   => JSON::false,
            # NPMplus keeps the stored password of an existing user when the password is empty
            items       => [{ username => $username, password => $password // '' }],
            clients     => @$allow ? [(map { { address => $_, directive => 'allow' } } @$allow),
                { address => 'all', directive => 'deny' }] : [],
            npmplus_description => 'Created by Hotte Lab Tools (Proxmox VE)',
        };

        my $res = $id ? _npm_api('PUT', "/nginx/access-lists/$id", $body) : _npm_api('POST', '/nginx/access-lists', $body);
        my $new_id = (ref($res) eq 'HASH' && $res->{id}) ? $res->{id} : $id;
        die "NPMplus did not return the access list.\n" if !$new_id || "$new_id" !~ /^[0-9]+$/;

        if ($param->{default} // 1) {
            my $cfg = _proxy_get_config();
            $cfg->{default_access_list_id} = int($new_id);
            _proxy_save_config($cfg);
        }

        return {
            success  => 1,
            id       => int($new_id),
            name     => $name,
            username => $username,
            allow    => join(', ', @$allow),
            # only a generated password is returned (once); NPMplus stores a hash, the plugin nothing
            ($generated ? (password => $password) : ()),
            message  => ($id ? "Access list '$name' updated" : "Access list '$name' created")
                . (@$allow ? ': listed addresses pass without password, all others need it.' : ': password for everybody.'),
        };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-route-access
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_route_access',
    proxyto_callback => $proxy_proxyto,
    path      => 'proxy-route-access',
    method    => 'POST',
    description => 'Set (or remove) the access list of an existing NPMplus proxy host.',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => { type => 'integer', minimum => 1, description => 'Proxy host ID.' },
            access_list_id => {
                type => 'integer', minimum => 0,
                description => 'Access list ID, 0 = no access list.',
            },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        local $PROXY_NODE = $param->{node};
        my $id = int($param->{id});
        my $acl = int($param->{access_list_id});
        if ($acl) {
            my $h = _npm_api('GET', "/nginx/proxy-hosts/$id") // {};
            die "Access protection needs SSL with 'Force SSL' on this host (the password would be sent in clear text).\n"
                if !(ref($h) eq 'HASH' && $h->{certificate_id} && $h->{ssl_forced});
        }
        # NPMplus ignores the ids unless the type is "custom" ("public" needs an empty list)
        _npm_api('PUT', "/nginx/proxy-hosts/$id", {
            npmplus_access_list_type => $acl ? 'custom' : 'public',
            npmplus_access_list_ids  => $acl ? [$acl] : [],
        });
        return {
            success => 1,
            message => $acl ? "Access list set for proxy host #$id." : "Access list removed from proxy host #$id.",
        };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-route
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_route_add',
    proxyto_callback => $proxy_proxyto,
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
        local $PROXY_NODE = $param->{node};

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
        if ($param->{access_list_id}) {
            # basic auth over plain http would send the password in clear text
            die "Access protection needs SSL with 'Force SSL' (the password would be sent in clear text).\n" if !($ssl && ($param->{ssl_forced} // 1));
            $body->{npmplus_access_list_type} = 'custom';
            $body->{npmplus_access_list_ids} = [int($param->{access_list_id})];
        }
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
    proxyto_callback => $proxy_proxyto,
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
        local $PROXY_NODE = $param->{node};
        my $id = int($param->{id});
        _npm_api('DELETE', "/nginx/proxy-hosts/$id");
        return { success => 1, message => "Proxy host #$id deleted." };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-pve-route
# Proxy host for the PVE web UI of a node, with ACME pass-through so the
# node can get its own Let's Encrypt certificate through NPMplus.
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_pve_route',
    proxyto_callback => $proxy_proxyto,
    path      => 'proxy-pve-route',
    method    => 'POST',
    description => 'Create an NPMplus proxy host for the PVE web UI (port 8006) of a node, with ACME http-01 '
        . 'pass-through to the node (NPMplus - Hotte feature).',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            domain => {
                type => 'string', format => 'dns-name', maxLength => 253,
                description => 'Domain for the PVE web UI (e.g. pve.example.com).',
            },
            target => {
                type => 'string', format => 'ipv4',
                description => 'IPv4 of the PVE node as seen from the NPMplus container.',
            },
            'target-node' => {
                type => 'string', format => 'pve-node', optional => 1,
                description => 'Name of the target node (only used for the description).',
            },
            'pve-port' => {
                type => 'integer', minimum => 1, maximum => 65535, optional => 1, default => 8006,
                description => 'Port of the PVE web UI.',
            },
            'acme-port' => {
                type => 'integer', minimum => 1, maximum => 65535, optional => 1, default => 80,
                description => 'Port on the node that answers ACME http-01 challenges (PVE standalone: 80).',
            },
            ssl => {
                type => 'boolean', optional => 1, default => 1,
                description => "Request a Let's Encrypt certificate for NPMplus too (HTTPS on the proxy).",
            },
            access_list_id => {
                type => 'integer', minimum => 1, optional => 1,
                description => 'NPMplus access list to apply (does not affect the ACME path).',
            },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        local $PROXY_NODE = $param->{node};

        my $domain = _proxy_parse_domains($param->{domain})->[0];
        die "Wildcard domains are not supported here.\n" if $domain =~ /^\*\./;
        my $ssl = $param->{ssl} // 1;
        my $name = $param->{'target-node'} // $param->{target};

        # refuse duplicates: one proxy host per domain
        my $hosts = _npm_api('GET', '/nginx/proxy-hosts') // [];
        foreach my $h (@$hosts) {
            next if ref($h) ne 'HASH';
            die "A proxy host for $domain already exists (#$h->{id}).\n"
                if grep { lc($_) eq $domain } @{ $h->{domain_names} // [] };
        }

        my $body = {
            domain_names   => [$domain],
            forward_scheme => 'https',
            forward_host   => $param->{target},
            forward_port   => int($param->{'pve-port'} // 8006),
            certificate_id => $ssl ? 'new' : 0,
            ssl_forced     => $ssl ? JSON::true : JSON::false,
            npmplus_acme_passthrough      => JSON::true,
            npmplus_acme_passthrough_port => int($param->{'acme-port'} // 80),
            # ISO/template uploads through the proxy
            npmplus_disable_proxy_request_buffering => JSON::true,
            npmplus_description => "Proxmox VE $name (hotte-pve-tools)",
        };
        if ($param->{access_list_id}) {
            die "Access protection needs SSL (the password would be sent in clear text).\n" if !$ssl;
            $body->{npmplus_access_list_type} = 'custom';
            $body->{npmplus_access_list_ids} = [int($param->{access_list_id})];
        }

        my $res = _npm_api('POST', '/nginx/proxy-hosts', $body);
        my $id = (ref($res) eq 'HASH') ? $res->{id} : '?';

        return {
            success => 1,
            id      => $id,
            message => "Proxy host #$id created: https://$domain -> https://$param->{target}:"
                . ($param->{'pve-port'} // 8006) . ", ACME challenges for other clients go to port "
                . ($param->{'acme-port'} // 80) . " of the node.",
        };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-create-lxc
# Create an LXC with NPMplus - Hotte via its own Proxmox installer
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_create_lxc',
    path      => 'proxy-create-lxc',
    method    => 'POST',
    proxyto   => 'node', # the CT is created on the node selected in the GUI
    description => 'Create a new LXC with NPMplus - Hotte (runs install/proxmox.sh of the project). Returns a task UPID.',
    protected  => 1,
    permissions => {
        description => 'Only root\@pam (the installer from GitHub runs as root on the host); also checks Sys.Modify on / and VM.Allocate on /vms/{ctid}.',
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
            network => {
                type => 'string', enum => ['private', 'lan', 'both'], optional => 1, default => 'lan',
                description => "'lan': one NIC from bridge/vlan/ip/gateway (the old behaviour). 'private': one NIC with a"
                    . " static IP on private_bridge (bridge without physical ports, needs a masquerade rule for internet"
                    . " during the install). 'both': LAN NIC as eth0 for the install, then a second NIC (eth1) on private_bridge.",
            },
            private_bridge => {
                type => 'string', format => 'pve-iface', optional => 1,
                description => "Private bridge for network=private|both.",
            },
            private_ip => {
                type => 'string', optional => 1, pattern => '\d{1,3}(?:\.\d{1,3}){3}/\d{1,2}',
                description => 'Static IPv4 in CIDR notation on private_bridge (must be inside its subnet and unused).',
            },
            'acme-email' => {
                type => 'string', optional => 1, maxLength => 254, pattern => '[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,63}',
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
            scope => {
                type => 'string', enum => ['node', 'cluster'], optional => 1, default => 'cluster',
                description => 'Use the new CT as the own NPMplus of this node (node) or as the cluster-wide one '
                    . '(cluster, used by all nodes without their own; replaces a previous cluster-wide one).',
            },
        },
    },
    returns => { type => 'string', description => 'Task UPID.' },
    code => sub {
        my ($param) = @_;
        local $PROXY_NODE = $param->{node};

        my $rpcenv = PVE::RPCEnvironment::get();
        my $authuser = $rpcenv->get_user();
        _require_root_pam('create the NPMplus container (the installer from GitHub runs as root on the host)');

        my $ctid = $param->{ctid};
        die "CT/VM $ctid already exists.\n"
            if -e "/etc/pve/lxc/$ctid.conf" || -e "/etc/pve/qemu-server/$ctid.conf"
                || PVE::Cluster::get_vmlist()->{ids}->{$ctid};
        my $network = $param->{network} // 'lan';
        my ($bridge, $vlan, $ip, $gateway) = ($param->{bridge} // 'vmbr0', $param->{vlan} // '',
            $param->{ip} // 'dhcp', $param->{gateway});
        my ($pbridge, $pip);
        if ($network ne 'lan') {
            $pbridge = $param->{private_bridge} // die "private_bridge is required for network=$network.\n";
            $pip = $param->{private_ip} // die "private_ip is required for network=$network (a private bridge has no DHCP).\n";
            my $node = PVE::INotify::nodename();
            my $br = _host_bridges()->{$pbridge}
                or die "Bridge $pbridge has no IPv4 address on node $node (the gateway of the private network).\n";
            my ($br_cidr) = @{ $br->{ips} };
            my ($br_addr) = split('/', $br_cidr);
            my ($paddr) = split('/', $pip);
            _nat_check_ipv4($paddr, 0);
            die "$pip is not inside the subnet $br_cidr of $pbridge.\n" if !_ip_in_net($paddr, $br_cidr);
            die "$pip is the address of the bridge itself.\n" if $paddr eq $br_addr;
            die "$paddr is already in use (host interface or a guest config).\n" if _used_ipv4()->{$paddr};
            if ($network eq 'private') {
                die "No masquerade rule covers $pip: the installer needs internet access. Create it first in"
                    . " Port Forwarding (masquerade) or the Network Wizard.\n"
                    if !_has_masquerade_for($node, $paddr);
                ($bridge, $vlan, $ip, $gateway) = ($pbridge, '', $pip, $br_addr);
            }
        }
        die "Gateway is required for a static IP.\n" if $ip ne 'dhcp' && !$gateway;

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
            BRIDGE           => $bridge,
            VLAN             => $vlan,
            IP               => $ip,
            GATEWAY          => $ip eq 'dhcp' ? '' : $gateway,
            UNPRIVILEGED     => 'yes',
            ONBOOT           => 'yes',
            ACME_EMAIL       => $param->{'acme-email'} // '',
            CROWDSEC         => $yn->($param->{crowdsec}),
            UNIFI_GUARD      => $yn->($param->{'unifi-guard'}),
            AUTO_UPDATE      => $yn->($param->{'auto-update'} // 1),
            AUTO_OS_UPDATE   => 'no',
        );

        my $worker = sub {
            require File::Temp;
            # random name (0700): a local user cannot pre-create or predict it
            my $tmpdir = File::Temp::tempdir('homelab-npmplus-XXXXXXXX', DIR => '/tmp');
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

            local $PROXY_NODE = $param->{node};
            my $sc = _proxy_scope($param->{scope} // 'cluster');
            _proxy_save_config({
                %{ _proxy_get_config($sc) }, ctid => int($ctid), port => 81, network => $network,
                ($pbridge ? (private_bridge => $pbridge, private_ip => $pip) : ()),
            }, $sc);
            print "\nCT $ctid is now " . ($sc->{scope} eq 'node' ? "the own NPMplus of node $sc->{node}" : 'the cluster-wide NPMplus') . ".\n";

            if ($network eq 'both') {
                # the installer creates exactly one NIC (LAN, eth0); add the private one now
                print "\nAdding the private NIC eth1 on $pbridge ($pip)...\n";
                run_command(['pct', 'set', $ctid, '-net1', "name=eth1,bridge=$pbridge,ip=$pip"],
                    timeout => 60, outfunc => sub { print "$_[0]\n"; }, errfunc => sub { print "$_[0]\n"; });
            }
            print "\nCT $ctid is ready. ";
            if ($network eq 'private') {
                print "It is only reachable on the private network ($pip). Forward ports 80/443 to it\n";
                print "(Reverse Proxy tab -> Port forward 80/443) and reach the admin UI (port 81) from the host\n";
                my ($paddr) = $pip =~ m!^([^/]+)!; # without the prefix
                print "or through an SSH tunnel: ssh -L 8081:$paddr:81 root\@<host>\n";
            } else {
                print "Open NPMplus at https://<CT-IP>:81, create the admin account,\n";
                print "then enter that login in the Reverse Proxy tab.\n";
            }
            # the installer sets no root password (locked) and the CT runs no SSH server
            print "\nThe CT has no root password (login locked) and no SSH server. Shell from the host:\n";
            print "  pct enter $ctid      (set a password there with 'passwd' if you need the console)\n";
        };

        return $rpcenv->fork_worker('homelabnpm', $ctid, $authuser, $worker);
    },
});

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/proxy-network
# Bridges of the node as network choices for the NPMplus LXC
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_network',
    path      => 'proxy-network',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # reads /etc/pve configs of all nodes
    description => 'Bridges of this node with their private/LAN role, masquerade state and a free IP suggestion.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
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
        local $PROXY_NODE = $param->{node};
        my $node = PVE::INotify::nodename();
        my $masq = _nat_get_config($node)->{masquerade};

        my @list;
        my ($default_bridge, $private_bridge, $private_fallback);
        my $bridges = _host_bridges();
        foreach my $name (sort keys %$bridges) {
            my $b = $bridges->{$name};
            my ($cidr) = @{ $b->{ips} };
            my ($addr) = split('/', $cidr);
            my $private = $b->{ports} ? 0 : 1;
            my @m = map { { source => "$_->{source}", oif => "$_->{oif}" } }
                grep { eval { _ip_in_net($addr, $_->{source}) } } @$masq;
            push @list, {
                name          => $name,
                ips           => $b->{ips},
                address       => $addr,
                cidr          => $cidr,
                ports         => $b->{ports},
                private       => $private ? 1 : 0,
                default_route => $b->{default_route} ? 1 : 0,
                masquerade    => \@m,
                internet      => @m ? 1 : 0,
                gateway       => $addr,
                suggested_ip  => $private ? _suggest_free_ip($cidr) : undef,
            };
            $default_bridge //= $name if $b->{default_route};
            if ($private) {
                $private_bridge //= $name if @m;
                $private_fallback //= $name;
            }
        }
        return {
            node           => $node,
            bridges        => \@list,
            default_bridge => $default_bridge,
            private_bridge => $private_bridge // $private_fallback,
        };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/proxy-forward
# One click: forward tcp 80+443 of the default-route interface to the NPMplus CT
# ============================================================
__PACKAGE__->register_method({
    name      => 'proxy_forward',
    proxyto_callback => $proxy_proxyto,
    protected => 1, # nft + systemctl
    path      => 'proxy-forward',
    method    => 'POST',
    description => 'Forward tcp 80 and 443 of the default-route interface of the node to the NPMplus CT'
        . ' (its private IP if it has one) and enable hairpin NAT. Port 81 (admin UI) is never forwarded.',
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            replace => {
                type => 'boolean', optional => 1, default => 0,
                description => 'Replace existing 80/443 forwards of that interface that point elsewhere (otherwise they are reported as a conflict).',
            },
            preview => { type => 'boolean', optional => 1, default => 0,
                description => 'Only return the nftables rules that would be added (and the forwards that would be replaced), change nothing.' },
            ignore_external => { type => 'boolean', optional => 1, default => 0,
                description => 'Forward although a DNAT rule outside the plugin catches tcp 80/443 on that interface (it stays; only one rule takes effect).' },
            sources => { type => 'string', optional => 1, maxLength => 1024,
                description => 'Allowed source IPv4 addresses/networks for port 443 (max. 32). Port 80 stays open for '
                    . "Let's Encrypt. Empty: from everywhere." },
            rollback => { type => 'integer', minimum => 0, maximum => 600, optional => 1, default => 0,
                description => 'Revert automatically after this many seconds (30-600) unless confirmed with safe-confirm (same mechanism as nat-forward on the uplink). 0 = no rollback.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        local $PROXY_NODE = $param->{node};

        my $ctid = _proxy_get_ctid() or die "NPMplus LXC not configured.\n";
        my @errs;
        die "LXC CT $ctid is not running.\n" if !_proxy_ct_running($ctid, \@errs);
        my $to_ip = _proxy_ct_ips($ctid, \@errs)->{ip}
            or die "Cannot determine the IPv4 address of CT $ctid" . (@errs ? " (@errs)" : '') . ".\n";
        my $iface = _proxy_default_iface()
            or die "This node has no default route interface (needed as the public side of the forward).\n";

        my $sources = _nat_parse_sources($param->{sources} // '');
        my $node = PVE::INotify::nodename();
        my $external = _nat_external_overlaps($iface, [{ proto => 'tcp', dport => '80' }, { proto => 'tcp', dport => '443' }]);

        if ($param->{preview}) {
            my $cfg = _nat_get_config($node);
            my $r = _proxy_forward_modify($cfg, $iface, $to_ip, $param->{replace}, $ctid, $sources);
            my %new = map { $_ => 1 } @{ $r->{ids} };
            my $pub = {};
            if ($cfg->{options}->{hairpin}) {
                foreach my $i (@{ _host_ipv4_ifaces() }) {
                    $pub->{ $i->{name} } = [map { (split('/', $_))[0] } @{ $i->{ips} }];
                }
            }
            my @lines = grep { /comment "(?:fwd|hairpin) (\d+)\b/ && $new{$1} } split(/\n/, _nat_ruleset($cfg, $pub));
            s/^\s+// foreach @lines;
            return {
                success => 1, preview => 1, rules => \@lines, iface => $iface, to_ip => $to_ip,
                added => $r->{added}, replaced => $r->{replaced}, external => $external,
                message => "$r->{added} port forward(s) would be added, " . scalar(@{ $r->{replaced} }) . " replaced.",
            };
        }
        die "tcp 80/443 on $iface is also forwarded by a rule outside the plugin: " . join('; ', @$external)
            . ". Only one of the rules takes effect. Remove the other rule first or use 'ignore_external'.\n"
            if @$external && !$param->{ignore_external};

        my $rb = $param->{rollback}
            ? _safe_begin('nat', $node, "NPMplus port forward 80/443 on $iface", $param->{rollback})
            : undef;
        my $r = eval { _proxy_forward_apply($node, $iface, $to_ip, $param->{replace}, $ctid, $sources) };
        if (my $err = $@) {
            if ($rb) {
                my $note = _safe_abort($rb->{id});
                if ($note ne '' && !ref($err)) {
                    $err =~ s/\s+$//;
                    $err .= "$note\n";
                }
            }
            die $err;
        }
        return {
            success  => 1,
            rollback => $rb,
            message  => "tcp 80/443 on $iface now forward to $to_ip ($r->{added} added, " . scalar(@{ $r->{replaced} })
                . " replaced), hairpin NAT enabled.",
            iface    => $iface,
            to_ip    => $to_ip,
            added    => $r->{added},
            replaced => $r->{replaced},
        };
    },
});

# ################################################################
# MODULE: Simple Firewall
# ################################################################
#
# Presets are plain PVE firewall rules, tagged in the rule comment with
# "(homelab-preset:<id>)". PVE keeps rule comments when it rewrites a .fw file
# (it drops our "# -- homelab-preset" header lines), so the tag is what we use
# to find, de-duplicate and remove preset rules.
#
# Scope 'cluster' writes /etc/pve/firewall/cluster.fw (all nodes),
# scope 'host' writes /etc/pve/nodes/<node>/host.fw (this node only).
#
# 'lockdown' restricts the management access PVE allows by itself (8006, 22,
# 3128, VNC, migration) to one network: PVE always adds the alias
# 'local_network' to the 'management' ipset, so we set that alias (cluster.fw)
# to the given source and make sure the input policy is DROP.

my $FW_CLUSTER_FILE = '/etc/pve/firewall/cluster.fw';
my $FW_STATE_FILE = "$PROXY_CONFIG_DIR/firewall-state.json";

# rule: [direction, action, proto, dport, label] or [direction, 'macro:Name(ACTION)', undef, undef, label]
my $FW_PRESETS = {
    webserver  => { name => 'Web Server / Reverse Proxy', rules => [
        ['IN', 'ACCEPT', 'tcp', '80', 'HTTP'], ['IN', 'ACCEPT', 'tcp', '443', 'HTTPS'] ] },
    ssh        => { name => 'SSH', rules => [ ['IN', 'ACCEPT', 'tcp', '22', 'SSH'] ] },
    mail       => { name => 'Mail Server', rules => [
        ['IN', 'ACCEPT', 'tcp', '25', 'SMTP'], ['IN', 'ACCEPT', 'tcp', '587', 'SMTP Submission'],
        ['IN', 'ACCEPT', 'tcp', '993', 'IMAPS'], ['IN', 'ACCEPT', 'tcp', '995', 'POP3S'] ] },
    dns        => { name => 'DNS', rules => [
        ['IN', 'ACCEPT', 'tcp', '53', 'DNS TCP'], ['IN', 'ACCEPT', 'udp', '53', 'DNS UDP'] ] },
    database   => { name => 'Database', rules => [
        ['IN', 'ACCEPT', 'tcp', '3306', 'MySQL'], ['IN', 'ACCEPT', 'tcp', '5432', 'PostgreSQL'] ] },
    monitoring => { name => 'Monitoring', rules => [
        ['IN', 'ACCEPT', 'tcp', '3000', 'Grafana'], ['IN', 'ACCEPT', 'tcp', '9090', 'Prometheus'],
        ['IN', 'ACCEPT', 'tcp', '9100', 'Node Exporter'] ] },
    pveaccess  => { name => 'PVE Access', rules => [
        ['IN', 'ACCEPT', 'tcp', '8006', 'PVE Web GUI'], ['IN', 'ACCEPT', 'tcp', '22', 'SSH'],
        ['IN', 'ACCEPT', 'tcp', '3128', 'SPICE Proxy'], ['IN', 'ACCEPT', 'tcp', '5900:5999', 'VNC console'] ] },
    cluster    => { name => 'Cluster network', need_source => 1, rules => [
        ['IN', 'ACCEPT', 'udp', '5405:5412', 'Corosync'], ['IN', 'ACCEPT', 'tcp', '22', 'SSH'],
        ['IN', 'ACCEPT', 'tcp', '8006', 'PVE API'], ['IN', 'ACCEPT', 'tcp', '3128', 'SPICE Proxy'],
        ['IN', 'ACCEPT', 'tcp', '60000:60050', 'Migration'] ] },
    pbs        => { name => 'Backup Server', rules => [ ['IN', 'ACCEPT', 'tcp', '8007', 'Proxmox Backup Server'] ] },
    ping       => { name => 'Ping', rules => [ ['IN', 'macro:Ping(ACCEPT)', undef, undef, 'Ping'] ] },
    wireguard  => { name => 'WireGuard', rules => [ ['IN', 'ACCEPT', 'udp', '51820', 'WireGuard'] ] },
    lockdown   => { name => 'Lockdown (management only from one network)', need_source => 1, cluster_only => 1, rules => [] },
};

my $fw_source_re = qr/^(?:\d{1,3}(?:\.\d{1,3}){3}(?:\/\d{1,2})?|[0-9a-fA-F:]+(?:\/\d{1,3})?|\+(?:dc\/|guest\/)?[A-Za-z][A-Za-z0-9_\-]{0,30})$/;

sub _fw_file {
    my ($scope, $node) = @_;
    return $scope eq 'host' ? "/etc/pve/nodes/$node/host.fw" : $FW_CLUSTER_FILE;
}

sub _fw_lock {
    my ($scope, $node, $code) = @_;
    my $res = PVE::Cluster::cfs_lock_firewall($scope eq 'host' ? "host-$node" : 'cluster', 10, $code);
    die $@ if $@;
    return $res;
}

sub _fw_tag { return "homelab-preset:$_[0]"; }

sub _fw_rule_line {
    my ($rule, $source, $preset) = @_;
    my ($dir, $action, $proto, $dport, $label) = @$rule;
    my $line = $dir;
    $line .= $action =~ /^macro:(.+)$/ ? " $1" : " $action";
    $line .= " -source $source" if $source;
    $line .= " -p $proto" if $proto;
    $line .= " -dport $dport" if $dport;
    $line .= " -log nolog";
    $line .= " # $label (" . _fw_tag($preset) . ")";
    return $line;
}

# Insert lines directly below a section header; create the section (in PVE's
# section order) if it does not exist.
sub _fw_section_add {
    my ($content, $header, $lines) = @_;
    my $hre = quotemeta($header);
    my $block = join("\n", @$lines) . "\n";
    if ($content =~ /^$hre[^\n]*\n/m) {
        $content =~ s/^($hre[^\n]*\n)/$1\n$block/m;
        return $content;
    }
    my @order = ('[OPTIONS]', '[ALIASES]', '[IPSET', '[RULES]', '[group');
    my ($idx) = grep { $order[$_] eq $header } 0 .. $#order;
    foreach my $later (@order[($idx // $#order) + 1 .. $#order]) {
        my $lre = quotemeta($later);
        if ($content =~ /^$lre/m) {
            $content =~ s/^($lre)/$header\n\n$block\n$1/m;
            return $content;
        }
    }
    $content .= "\n" if length($content) && $content !~ /\n$/;
    $content .= "\n$header\n\n$block";
    return $content;
}

sub _fw_get_option {
    my ($content, $opt) = @_;
    my $in = 0;
    foreach my $line (split(/\n/, $content)) {
        if ($line =~ /^\[/) { $in = ($line =~ /^\[OPTIONS\]/i) ? 1 : 0; next; }
        return lc($1) if $in && $line =~ /^\s*\Q$opt\E:\s*(\S+)/i;
    }
    return undef;
}

sub _fw_set_option {
    my ($content, $opt, $value) = @_;
    my $out = '';
    my ($in, $done) = (0, 0);
    foreach my $line (split(/\n/, $content, -1)) {
        if ($line =~ /^\[/) { $in = ($line =~ /^\[OPTIONS\]/i) ? 1 : 0; }
        elsif ($in && $line =~ /^\s*\Q$opt\E:/i) {
            $line = defined($value) ? "$opt: $value" : undef;
            $done = 1;
        }
        $out .= "$line\n" if defined($line);
    }
    $out =~ s/\n$//;
    return $out if $done || !defined($value);
    return _fw_section_add($out, '[OPTIONS]', ["$opt: $value"]);
}

# preset id => number of tagged lines, per file content
sub _fw_applied_presets {
    my ($content) = @_;
    my %res;
    $res{$1}++ while $content =~ /\(homelab-preset:([a-z]+)\)/g;
    return \%res;
}

sub _fw_read_state {
    return {} if !-f $FW_STATE_FILE;
    my $s = eval { decode_json(file_get_contents($FW_STATE_FILE)) };
    return ref($s) eq 'HASH' ? $s : {};
}

sub _fw_write_state {
    my ($state) = @_;
    mkdir($PROXY_CONFIG_DIR, 0755) if !-d $PROXY_CONFIG_DIR;
    PVE::Tools::file_set_contents($FW_STATE_FILE, JSON->new->canonical->encode($state));
}

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/firewall-overview
# ============================================================
__PACKAGE__->register_method({
    name      => 'firewall_overview',
    proxyto   => 'node',
    path      => 'firewall-overview',
    method    => 'GET',
    description => 'Get firewall status overview: DC/host status, backend, applied presets, guest firewall states.',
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

        my $node = $param->{node};
        my $read = sub { my $f = shift; return -f $f ? (eval { file_get_contents($f) } // '') : ''; };

        my $cluster = $read->($FW_CLUSTER_FILE);
        my $host = $read->(_fw_file('host', $node));

        my $dc_enabled = (_fw_get_option($cluster, 'enable') // '0') eq '1' ? 1 : 0;
        # host firewall is on by default; only 'enable: 0' in host.fw turns it off
        my $host_opt = _fw_get_option($host, 'enable');
        my $host_enabled = (defined($host_opt) && $host_opt eq '0') ? 0 : 1;
        my $backend = (_fw_get_option($host, 'nftables') // '0') eq '1' ? 'nftables' : 'iptables';
        my $policy_in = uc(_fw_get_option($cluster, 'policy_in') // 'DROP');

        my ($mgmt_net) = $cluster =~ /^\s*local_network\s+(\S+)/mi;

        my $presets = [];
        foreach my $id (sort keys %$FW_PRESETS) {
            my $p = $FW_PRESETS->{$id};
            push @$presets, {
                id => $id, name => $p->{name},
                need_source => $p->{need_source} ? 1 : 0,
                cluster_only => $p->{cluster_only} ? 1 : 0,
                ports => join(', ', map { $_->[1] =~ /^macro:(\w+)/ ? $1 : uc($_->[2]) . " $_->[3]" } @{ $p->{rules} }),
            };
        }

        # --- Guest firewall overview (guests of this node) ---
        my @guests;
        foreach my $d (['/etc/pve/qemu-server', 'qemu'], ['/etc/pve/lxc', 'lxc']) {
            my ($dir, $type) = @$d;
            next if !-d $dir || !opendir(my $dh, $dir);
            while (my $f = readdir($dh)) {
                next unless $f =~ /^(\d+)\.conf$/;
                my $info = _get_guest_firewall_info(int($1), $type);
                push @guests, $info if $info;
            }
            closedir($dh);
        }
        @guests = sort { $a->{vmid} <=> $b->{vmid} } @guests;

        return {
            datacenter_enabled => $dc_enabled,
            host_enabled       => $host_enabled,
            backend            => $backend,
            policy_in          => $policy_in,
            management_net     => $mgmt_net // '',
            presets            => $presets,
            applied            => {
                cluster => _fw_applied_presets($cluster),
                host    => _fw_applied_presets($host),
            },
            guests             => \@guests,
        };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/firewall-preset
# ============================================================
__PACKAGE__->register_method({
    name      => 'firewall_preset',
    path      => 'firewall-preset',
    method    => 'POST',
    description => 'Apply a firewall preset to cluster.fw (all nodes) or host.fw (this node).',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            preset => { type => 'string', enum => [sort keys %$FW_PRESETS], description => 'Preset to apply.' },
            scope => {
                type => 'string', enum => ['cluster', 'host'], optional => 1, default => 'cluster',
                description => 'cluster.fw (all nodes) or host.fw of this node.',
            },
            source => {
                type => 'string', optional => 1, maxLength => 64,
                description => 'Only allow from this source (IP, CIDR or +ipset). Required for lockdown/cluster.',
            },
            preview => { type => 'boolean', optional => 1, default => 0,
                description => 'Only return the lines that would be written (and for lockdown the client IP check).' },
            force => { type => 'boolean', optional => 1, default => 0,
                description => 'Lockdown: apply even if the requesting client IP is not inside source.' },
            rollback => { type => 'integer', minimum => 0, maximum => 600, optional => 1, default => 0,
                description => 'Lockdown: revert automatically after this many seconds (30-600) unless confirmed '
                    . 'with safe-confirm. 0 = no rollback.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;

        my ($node, $preset) = ($param->{node}, $param->{preset});
        my $p = $FW_PRESETS->{$preset} or die "Unknown preset '$preset'.\n";
        my $scope = $p->{cluster_only} ? 'cluster' : ($param->{scope} // 'cluster');
        my $source = $param->{source};
        if (defined($source) && length($source)) {
            die "Invalid source '$source'.\n" if $source !~ $fw_source_re;
        } else {
            undef $source;
        }
        die "Preset '$p->{name}' needs a source network.\n" if $p->{need_source} && !$source;

        my $file = _fw_file($scope, $node);

        if ($preset eq 'lockdown') {
            die "Lockdown needs an IPv4/IPv6 network, not an ipset.\n" if $source =~ /^\+/;
            # The requesting client must be inside the new management network. Requests
            # without client IP (pvesh on the host) and from localhost cannot lock out.
            my $client = _ip_normalize(eval { PVE::RPCEnvironment::get()->get_client_ip() });
            my $local = !defined($client) || $client eq '' || $client =~ /^(?:127\.|::1$)/;
            my $client_ok = ($local || _ip_in_cidr($client, $source)) ? 1 : 0;

            # returns (new content, [changed lines], previous policy_in)
            my $build = sub {
                my ($content) = @_;
                my ($cur) = $content =~ /^\s*local_network\s+(\S+)/mi;
                if (defined($cur) && $content !~ /^\s*local_network\s+\S+\s*#.*homelab-preset:lockdown/mi) {
                    die "Alias 'local_network' is already defined ($cur) outside of this plugin. "
                        . "Change it under Datacenter -> Firewall -> Alias.\n";
                }
                $content =~ s/^\s*local_network\s+\S+[^\n]*\n//mi;
                my $alias = "local_network $source # management network (" . _fw_tag('lockdown') . ")";
                $content = _fw_section_add($content, '[ALIASES]', [$alias]);
                my @changes = ("[ALIASES] $alias");
                my $policy = uc(_fw_get_option($content, 'policy_in') // 'DROP');
                if ($policy ne 'DROP') {
                    $content = _fw_set_option($content, 'policy_in', 'DROP');
                    push @changes, "[OPTIONS] policy_in: DROP (was $policy)";
                }
                return ($content, \@changes, $policy);
            };

            if ($param->{preview}) {
                my (undef, $changes) = $build->(-f $file ? file_get_contents($file) : '');
                return {
                    success => 1, preview => 1, file => $file, changes => $changes, rules_added => 0,
                    client_ip => $client // '', client_in_source => $client_ok,
                    message => $client_ok ? 'Client IP check passed.'
                        : "Your client IP $client is not inside $source - you would lock yourself out.",
                };
            }
            die "Your client IP $client is not inside $source - this would lock you out. "
                . "Use 'force' to apply anyway.\n" if !$client_ok && !$param->{force};

            # snapshot on the node that handles this request (the one the client talks to)
            my $rb = $param->{rollback}
                ? _safe_begin('firewall', PVE::INotify::nodename(), "firewall lockdown ($source)", $param->{rollback})
                : undef;
            my $msg = eval {
                _fw_lock('cluster', $node, sub {
                    my $content = -f $file ? file_get_contents($file) : '';
                    my ($new, undef, $policy) = $build->($content);
                    my @msg = ("management access (8006, 22, 3128, VNC, migration) only from $source");
                    if ($policy ne 'DROP') {
                        my $state = _fw_read_state();
                        $state->{lockdown_prev_policy_in} = $policy;
                        _fw_write_state($state);
                        push @msg, "input policy $policy -> DROP";
                    }
                    mkdir('/etc/pve/firewall', 0755) if !-d '/etc/pve/firewall';
                    PVE::Tools::file_set_contents($file, $new);
                    return join(', ', @msg);
                });
            };
            if (my $err = $@) {
                if ($rb) {
                    my $note = _safe_abort($rb->{id});
                    if ($note ne '' && !ref($err)) {
                        $err =~ s/\s+$//;
                        $err .= "$note\n";
                    }
                }
                die $err;
            }
            my $dc = -f $file ? (_fw_get_option(file_get_contents($file), 'enable') // '0') : '0';
            $msg .= $dc eq '1' ? '.' : '. Note: the datacenter firewall is disabled, nothing is enforced yet.';
            return { success => 1, message => "Lockdown applied: $msg", rules_added => 0, rollback => $rb };
        }

        my @lines = map { _fw_rule_line($_, $source, $preset) } @{ $p->{rules} };

        if ($param->{preview}) {
            my $content = -f $file ? file_get_contents($file) : '';
            my @new = grep { my $re = quotemeta($_); $content !~ /^\s*$re\s*$/m } @lines;
            return { success => 1, preview => 1, file => $file, changes => [map { "[RULES] $_" } @new],
                rules_added => 0, message => scalar(@new) . ' rule(s) would be added.' };
        }

        my $new_rules = _fw_lock($scope, $node, sub {
            my $content = -f $file ? file_get_contents($file) : '';
            my @new = grep { my $re = quotemeta($_); $content !~ /^\s*$re\s*$/m } @lines;
            return [] if !@new;
            $content = _fw_section_add($content, '[RULES]',
                ["# -- " . _fw_tag($preset) . " ($p->{name}) --", @new]);
            mkdir('/etc/pve/firewall', 0755) if $scope eq 'cluster' && !-d '/etc/pve/firewall';
            PVE::Tools::file_set_contents($file, $content);
            return \@new;
        });

        my $where = $scope eq 'host' ? "host.fw of $node" : 'cluster.fw';
        return {
            success     => 1,
            message     => @$new_rules
                ? "Preset '$p->{name}' applied to $where: " . scalar(@$new_rules) . " rule(s) added."
                : "Preset '$p->{name}' rules already exist in $where. No changes made.",
            rules_added => scalar(@$new_rules),
        };
    },
});

# ============================================================
# DELETE /api2/json/nodes/{node}/homelab-tools/firewall-preset
# ============================================================
__PACKAGE__->register_method({
    name      => 'firewall_preset_remove',
    path      => 'firewall-preset',
    method    => 'DELETE',
    description => 'Remove all rules of a preset (identified by their homelab-preset tag) from cluster.fw or host.fw.',
    protected  => 1,
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            preset => { type => 'string', enum => [sort keys %$FW_PRESETS] },
            scope => { type => 'string', enum => ['cluster', 'host'], optional => 1, default => 'cluster' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my ($node, $preset) = ($param->{node}, $param->{preset});
        my $p = $FW_PRESETS->{$preset};
        my $scope = $p->{cluster_only} ? 'cluster' : ($param->{scope} // 'cluster');
        my $file = _fw_file($scope, $node);
        my $tag = quotemeta(_fw_tag($preset));

        my $removed = _fw_lock($scope, $node, sub {
            return 0 if !-f $file;
            my $content = file_get_contents($file);
            my $n = 0;
            my @keep;
            foreach my $line (split(/\n/, $content, -1)) {
                if ($line =~ /\($tag\)/ || $line =~ /^#\s*--\s*$tag\b/) {
                    $n++ if $line !~ /^#/;
                    next;
                }
                push @keep, $line;
            }
            $content = join("\n", @keep);
            if ($preset eq 'lockdown') {
                my $state = _fw_read_state();
                if (my $prev = delete $state->{lockdown_prev_policy_in}) {
                    $content = _fw_set_option($content, 'policy_in', $prev);
                    _fw_write_state($state);
                }
            }
            $content =~ s/\n{3,}/\n\n/g;
            PVE::Tools::file_set_contents($file, $content) if $n;
            return $n;
        });

        my $where = $scope eq 'host' ? "host.fw of $node" : 'cluster.fw';
        return {
            success => 1,
            removed => $removed,
            message => $removed
                ? "Preset '$p->{name}' removed from $where ($removed entr" . ($removed == 1 ? 'y' : 'ies') . ")."
                : "No rules of preset '$p->{name}' found in $where.",
        };
    },
});

# ################################################################
# MODULE: Host Backup (proxmox-backup-client -> Proxmox Backup Server)
# ################################################################
#
# Backs up host paths (e.g. /etc, /etc/pve, /root) as pxar archives of
# backup type 'host' to a PBS datastore. Config and timer are per node:
#   /etc/pve/homelab-tools/host-backup/<node>.json      settings (no secrets)
#   /etc/pve/priv/homelab-tools/host-backup-<node>.json  { secret } (root only)
#   /etc/pve/priv/homelab-tools/host-backup-<node>.key   encryption key (optional)
#   /etc/systemd/system/pve-homelab-host-backup.{service,timer}  (node-local)
# The timer calls 'pvesh create .../host-backup-run', so scheduled runs show up
# in the PVE task log like manual runs.

my $HB_CONFIG_DIR = "$PROXY_CONFIG_DIR/host-backup";
my $HB_UNIT = 'pve-homelab-host-backup';
my $HB_UNIT_DIR = '/etc/systemd/system';
my $HB_STATE_DIR = '/var/lib/pve-homelab-tools';
my $HB_STATE_FILE = "$HB_STATE_DIR/host-backup-last.json";
my $HB_LOCK_FILE = '/run/lock/pve-homelab-host-backup.lck';
# Not below /root: /root is a default backup path, restored copies (incl. etc_pve/priv) would be backed up again
my $HB_RESTORE_BASE = '/var/lib/pve-homelab-tools/host-backup-restore';
my $PBS_CLIENT = '/usr/bin/proxmox-backup-client';

# Suggested paths shown in the GUI (default => preselected for a new config)
my $HB_SUGGESTED_PATHS = [
    { path => '/etc',                 default => 1, label => 'System configuration (network/interfaces, hosts, fstab, apt, ssh, ...)' },
    { path => '/etc/pve',             default => 1, label => 'PVE configuration (VM/CT configs, storage.cfg, firewall, users) - own filesystem, needs its own archive' },
    { path => '/root',                default => 1, label => 'Home of root (scripts, ssh keys)' },
    { path => '/var/spool/cron',      default => 1, label => 'Crontabs' },
    { path => '/usr/local',           default => 1, label => 'Locally installed scripts and tools' },
    { path => '/var/lib/pve-cluster', default => 0, label => 'pmxcfs database (config.db) - /etc/pve already covers its content' },
    { path => '/var/lib/vz/snippets', default => 0, label => 'Cloud-init snippets / hook scripts' },
    { path => '/opt',                 default => 0, label => 'Optional software' },
    { path => '/home',                default => 0, label => 'User home directories' },
];

# Exclude patterns are matched relative to each archive root (a leading / anchors there), not to the host
my $HB_DEFAULT_EXCLUDES = ['*.tmp', '/.cache'];

my $hb_path_re = qr!^/(?:[A-Za-z0-9._\-+@]+/?)*$!;
my $hb_exclude_re = qr{^[A-Za-z0-9._\-+@/*?\[\]!]{1,200}$};

sub _hb_config_file { return "$HB_CONFIG_DIR/$_[0].json"; }
sub _hb_secret_file { return "$PROXY_PRIV_DIR/host-backup-$_[0].json"; }
sub _hb_key_file    { return "$PROXY_PRIV_DIR/host-backup-$_[0].key"; }

sub _hb_get_config {
    my ($node) = @_;
    my $f = _hb_config_file($node);
    return {} if !-f $f;
    my $cfg = eval { decode_json(file_get_contents($f)) };
    return ref($cfg) eq 'HASH' ? $cfg : {};
}

sub _hb_save_config {
    my ($node, $cfg) = @_;
    PVE::Cluster::cfs_lock_domain($PROXY_LOCK_DOMAIN, 10, sub {
        mkdir($PROXY_CONFIG_DIR, 0755) if !-d $PROXY_CONFIG_DIR;
        mkdir($HB_CONFIG_DIR, 0755) if !-d $HB_CONFIG_DIR;
        PVE::Tools::file_set_contents(_hb_config_file($node), JSON->new->canonical->pretty->encode($cfg));
    });
    die $@ if $@;
}

# PBS storages of PVE (Datacenter -> Storage) whose settings the dialog can copy.
# Their password never leaves the host: the host backup can use it via 'secret-storage'.
sub _hb_pbs_storages {
    my $scfg = PVE::Storage::config();
    my @list;
    foreach my $sid (sort keys %{ $scfg->{ids} // {} }) {
        my $d = $scfg->{ids}->{$sid};
        next if ref($d) ne 'HASH' || ($d->{type} // '') ne 'pbs';
        next if $sid !~ /^([a-z][a-z0-9\-_.]*[a-z0-9])$/i;
        my $id = $1;
        push @list, {
            storage      => $id,
            server       => $d->{server} // '',
            port         => $d->{port} // 8007,
            datastore    => $d->{datastore} // '',
            namespace    => $d->{namespace} // '',
            username     => $d->{username} // '',
            fingerprint  => $d->{fingerprint} // '',
            disabled     => $d->{disable} ? 1 : 0,
            password_set => -f _hb_storage_pw_file($id) ? 1 : 0,
            encrypted    => -f "/etc/pve/priv/storage/$id.enc" ? 1 : 0,
        };
    }
    return \@list;
}

# Same file name as PVE::Storage::PBSPlugin::pbs_password_file_name
sub _hb_storage_pw_file { return "/etc/pve/priv/storage/$_[0].pw"; }

# Password of a PBS storage, read at every use (a changed storage password is picked up)
sub _hb_storage_secret {
    my ($sid) = @_;
    my $d = PVE::Storage::config()->{ids}->{$sid};
    die "PBS storage '$sid' does not exist (any more) - choose it again or enter the password.\n"
        if ref($d) ne 'HASH' || ($d->{type} // '') ne 'pbs';
    my $f = _hb_storage_pw_file($sid);
    die "PBS storage '$sid' has no stored password.\n" if !-f $f;
    my $pw = file_get_contents($f);
    chomp($pw);
    die "PBS storage '$sid' has no stored password.\n" if !length($pw);
    return $pw;
}

sub _hb_get_secret {
    my ($node, $cfg) = @_;
    return scalar(eval { _hb_storage_secret($cfg->{'secret-storage'}) }) if $cfg && $cfg->{'secret-storage'};
    my $f = _hb_secret_file($node);
    return undef if !-f $f;
    my $s = eval { decode_json(file_get_contents($f)) };
    return (ref($s) eq 'HASH' && defined($s->{secret}) && length($s->{secret})) ? $s->{secret} : undef;
}

sub _hb_save_secret {
    my ($node, $secret) = @_;
    mkdir($PROXY_PRIV_DIR, 0700) if !-d $PROXY_PRIV_DIR;
    PVE::Tools::file_set_contents(_hb_secret_file($node), encode_json({ secret => $secret }), 0600);
}

# user@realm[!token]@server[:port]:datastore
sub _hb_repository {
    my ($cfg) = @_;
    die "PBS target not configured.\n" if !$cfg->{server} || !$cfg->{datastore} || !$cfg->{username};
    my $server = $cfg->{server};
    $server = "[$server]" if $server =~ /:/; # IPv6
    my $port = $cfg->{port} && $cfg->{port} != 8007 ? ":$cfg->{port}" : '';
    return "$cfg->{username}\@$server$port:$cfg->{datastore}";
}

# Archive name for a path: /etc -> etc.pxar, /etc/pve -> etc_pve.pxar, / -> rootfs.pxar
sub _hb_archive_names {
    my ($paths) = @_;
    my (%used, @res);
    foreach my $p (@$paths) {
        my $name = $p;
        $name =~ s!^/+!!;
        $name =~ s!/+$!!;
        $name =~ s![^A-Za-z0-9_\-]+!_!g;
        $name = 'rootfs' if $name eq '';
        $name = substr($name, 0, 60);
        my $n = $name;
        my $i = 2;
        $n = "${name}_" . $i++ while $used{$n};
        $used{$n} = 1;
        push @res, ["$n.pxar", $p];
    }
    return \@res;
}

sub _hb_parse_list {
    my ($str, $re, $what, $max) = @_;
    my @items = grep { length } split(/[\s,;]+/, $str // '');
    my (%seen, @res);
    foreach my $i (@items) {
        die "Invalid $what '$i'.\n" if $i !~ $re || $i =~ m!(?:^|/)\.\.?(?:/|$)!;
        $i =~ s!(.)/+$!$1! if $what eq 'path';
        push @res, $i if !$seen{$i}++;
    }
    die "Too many entries for $what (max $max).\n" if @res > $max;
    return \@res;
}

# Environment for proxmox-backup-client (secret never in argv)
sub _hb_env {
    my ($node, $cfg) = @_;
    my $secret = $cfg->{'secret-storage'}
        ? _hb_storage_secret($cfg->{'secret-storage'})
        : (_hb_get_secret($node) // die "No PBS password/token secret stored.\n");
    my %env = (PBS_REPOSITORY => _hb_repository($cfg), PBS_PASSWORD => $secret);
    $env{PBS_FINGERPRINT} = $cfg->{fingerprint} if $cfg->{fingerprint};
    return %env;
}

sub _hb_common_args {
    my ($cfg) = @_;
    my @args;
    push @args, '--ns', $cfg->{namespace} if $cfg->{namespace};
    return @args;
}

sub _hb_crypt_args {
    my ($node, $cfg) = @_;
    if ($cfg->{encrypt}) {
        my $key = _hb_key_file($node);
        die "Encryption is enabled but the key file $key is missing.\n" if !-f $key;
        return ('--keyfile', $key);
    }
    return ('--crypt-mode', 'none');
}

# Run proxmox-backup-client; returns stdout. Dies with the client's error text.
sub _hb_client {
    my ($node, $cfg, $args, %opts) = @_;
    die "proxmox-backup-client not found (apt install proxmox-backup-client).\n" if !-x $PBS_CLIENT;
    my %env = _hb_env($node, $cfg);
    my ($out, $err) = ('', '');
    local @ENV{keys %env} = values %env;
    # keep the end of stderr even with a custom errfunc, so the error message names the cause
    my $errfunc = $opts{errfunc};
    my $collect = sub {
        $errfunc->($_[0]) if $errfunc;
        $err .= "$_[0]\n";
        $err = substr($err, -4000) if length($err) > 8000;
    };
    eval {
        run_command([$PBS_CLIENT, @$args],
            outfunc => $opts{outfunc} // sub { $out .= "$_[0]\n"; },
            errfunc => $collect,
            timeout => $opts{timeout} // 60,
        );
    };
    if (my $e = $@) {
        $err =~ s/\s+$//;
        $err = substr($err, -600) if length($err) > 600;
        die(($err ne '' ? "$err\n" : $e));
    }
    return $out;
}

sub _hb_systemd_show {
    my ($unit) = @_;
    my $res = {};
    eval {
        run_command(['systemctl', 'show', '--timestamp=unix', $unit,
                '-p', 'ActiveState', '-p', 'UnitFileState', '-p', 'NextElapseUSecRealtime', '-p', 'LastTriggerUSec'],
            outfunc => sub { $res->{$1} = $2 if $_[0] =~ /^(\w+)=(.*)$/; }, noerr => 1, timeout => 10);
    };
    foreach my $k (qw(NextElapseUSecRealtime LastTriggerUSec)) {
        $res->{$k} = ($res->{$k} // '') =~ /^@(\d+)/ ? int($1) : undef;
    }
    if (!defined($res->{NextElapseUSecRealtime}) && ($res->{ActiveState} // '') eq 'active') {
        # fallback: list-timers JSON has 'next' in microseconds
        my $json = '';
        eval {
            run_command(['systemctl', 'list-timers', '--all', '--output=json', $unit],
                outfunc => sub { $json .= $_[0]; }, errfunc => sub {}, noerr => 1, timeout => 10);
        };
        my $list = eval { decode_json($json) } // [];
        my $next = (ref($list) eq 'ARRAY' && ref($list->[0]) eq 'HASH') ? $list->[0]->{next} : undef;
        $res->{NextElapseUSecRealtime} = int($next / 1_000_000) if $next && $next =~ /^\d+$/;
    }
    return $res;
}

sub _hb_validate_schedule {
    my ($schedule) = @_;
    die "Invalid schedule '$schedule'.\n" if $schedule !~ /^[A-Za-z0-9 ,.:*\/~\-]{1,100}$/;
    my $ok = 0;
    eval {
        run_command(['systemd-analyze', 'calendar', $schedule], outfunc => sub {}, errfunc => sub {}, timeout => 10);
        $ok = 1;
    };
    die "Invalid schedule '$schedule' (systemd calendar syntax, e.g. '*-*-* 02:30' or 'Sun 03:00').\n" if !$ok;
}

# Write/enable or disable the systemd timer for this node
sub _hb_apply_timer {
    my ($node, $cfg) = @_;
    my $service = "$HB_UNIT_DIR/$HB_UNIT.service";
    my $timer = "$HB_UNIT_DIR/$HB_UNIT.timer";

    if (!$cfg->{schedule_enabled} || !$cfg->{schedule}) {
        if (-f $timer) {
            run_command(['systemctl', 'disable', '--now', "$HB_UNIT.timer"], noerr => 1, timeout => 30);
        }
        return 'schedule disabled';
    }

    PVE::Tools::file_set_contents($service, <<"UNIT");
# generated by Hotte Lab Tools for Proxmox VE - edit in the GUI (Node -> Host Backup)
[Unit]
Description=Hotte Lab Tools: host backup to Proxmox Backup Server
After=network-online.target pve-cluster.service pvedaemon.service
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/pvesh create /nodes/$node/homelab-tools/host-backup-run
Nice=10
IOSchedulingClass=idle
UNIT

    PVE::Tools::file_set_contents($timer, <<"UNIT");
# generated by Hotte Lab Tools for Proxmox VE - edit in the GUI (Node -> Host Backup)
[Unit]
Description=Hotte Lab Tools: scheduled host backup

[Timer]
OnCalendar=$cfg->{schedule}
Persistent=true
RandomizedDelaySec=300

[Install]
WantedBy=timers.target
UNIT

    run_command(['systemctl', 'daemon-reload'], timeout => 30);
    run_command(['systemctl', 'enable', "$HB_UNIT.timer"], timeout => 30);
    run_command(['systemctl', 'restart', "$HB_UNIT.timer"], timeout => 30);
    return "schedule '$cfg->{schedule}' active";
}

# Notification via the PVE notification system (Datacenter -> Notifications).
# Template: /usr/share/pve-manager/templates/default/homelab-host-backup-{subject,body}.txt.hbs
# (installed by the plugin). Matchers can filter on the field type=homelab-host-backup.
sub _hb_notify {
    my ($node, $cfg, $result, $err, $start, $upid) = @_;
    my $mode = $cfg->{notify} // 'failure';
    return if $mode eq 'never';
    my $ok = !$err && $result eq 'ok';
    return if $mode eq 'failure' && $ok;

    eval {
        require PVE::Notify;
        my $status = $err ? 'failed' : ($ok ? 'ok' : 'warning');
        my $msg = $err ? "$err" : ($ok ? 'Backup finished.' : "Backup finished, $result.");
        chomp($msg);
        my $data = {
            %{ PVE::Notify::common_template_data() },
            status   => $status,
            message  => $msg,
            node     => $node,
            server   => $cfg->{server} // '',
            datastore => $cfg->{datastore} // '',
            duration => (time() - $start) . 's',
            upid     => $upid // '',
        };
        my $fields = { type => 'homelab-host-backup', hostname => $node };
        my $sev = $err ? 'error' : ($ok ? 'info' : 'warning');
        PVE::Notify::notify($sev, 'homelab-host-backup', $data, $fields);
        print "notification sent ($sev)\n";
    };
    print "WARN: sending the notification failed: $@" if $@;
}

sub _hb_write_state {
    my ($state) = @_;
    eval {
        mkdir($HB_STATE_DIR, 0755) if !-d $HB_STATE_DIR;
        PVE::Tools::file_set_contents($HB_STATE_FILE, encode_json($state));
    };
    warn "could not write $HB_STATE_FILE: $@" if $@;
}

sub _hb_read_state {
    return undef if !-f $HB_STATE_FILE;
    my $s = eval { decode_json(file_get_contents($HB_STATE_FILE)) };
    return ref($s) eq 'HASH' ? $s : undef;
}

# Untainted: the id becomes part of the task UPID (log file path, a taint sink in pvedaemon)
sub _hb_backup_id {
    my ($node, $cfg) = @_;
    my $id = $cfg->{'backup-id'} || $node;
    return _untaint_re($id, qr/[A-Za-z0-9_][A-Za-z0-9._\-]{0,63}/, 'backup ID');
}

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/host-backup-status
# ============================================================
__PACKAGE__->register_method({
    name      => 'host_backup_status',
    protected => 1, # reads /etc/pve/priv, runs as root in pvedaemon
    path      => 'host-backup-status',
    method    => 'GET',
    proxyto   => 'node',
    description => 'Host backup configuration (without secrets), schedule and last result.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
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
        my $node = $param->{node};

        my $cfg = _hb_get_config($node);
        my $version = '';
        if (-x $PBS_CLIENT) {
            eval {
                run_command([$PBS_CLIENT, 'version'], outfunc => sub { $version .= $_[0]; },
                    errfunc => sub {}, noerr => 1, timeout => 10);
            };
            $version = $1 if $version =~ /version:\s*(\S+)/i || $version =~ /(\d+\.\d+\.\d+\S*)/;
        }

        my $timer = -f "$HB_UNIT_DIR/$HB_UNIT.timer" ? _hb_systemd_show("$HB_UNIT.timer") : {};

        my $configured = ($cfg->{server} && $cfg->{datastore} && $cfg->{username}) ? 1 : 0;
        return {
            configured       => $configured,
            client_installed => -x $PBS_CLIENT ? 1 : 0,
            client_version   => $version,
            config           => $cfg,
            repository       => $configured ? _hb_repository($cfg) : '',
            backup_id        => _hb_backup_id($node, $cfg),
            secret_set       => _hb_get_secret($node, $cfg) ? 1 : 0,
            key_present      => -f _hb_key_file($node) ? 1 : 0,
            archives         => [map { { archive => $_->[0], path => $_->[1] } } @{ _hb_archive_names($cfg->{paths} // []) }],
            suggested_paths  => $HB_SUGGESTED_PATHS,
            default_excludes => $HB_DEFAULT_EXCLUDES,
            timer_active     => ($timer->{ActiveState} // '') eq 'active' ? 1 : 0,
            next_run         => $timer->{NextElapseUSecRealtime},
            last_trigger     => $timer->{LastTriggerUSec},
            last             => _hb_read_state(),
        };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/host-backup-config
# ============================================================
__PACKAGE__->register_method({
    name      => 'host_backup_config',
    path      => 'host-backup-config',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Save the host backup settings (full replace; omitted optional values are cleared, the secret is kept if omitted) and apply the schedule.',
    permissions => {
        description => 'Only root\@pam: the settings decide which host files (e.g. /etc, keys) are sent to which server.',
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            server => {
                type => 'string', maxLength => 253, pattern => '(?:[A-Za-z0-9.\-]+|[0-9A-Fa-f:]+)',
                description => 'PBS host name or IP.',
            },
            port => { type => 'integer', minimum => 1, maximum => 65535, optional => 1, default => 8007 },
            datastore => {
                type => 'string', maxLength => 64, pattern => '[A-Za-z0-9_][A-Za-z0-9._\-]*',
            },
            namespace => {
                type => 'string', optional => 1, maxLength => 255,
                pattern => '[A-Za-z0-9_][A-Za-z0-9._\-]*(?:/[A-Za-z0-9_][A-Za-z0-9._\-]*){0,7}',
            },
            username => {
                type => 'string', maxLength => 128,
                pattern => '[^\s:@!]+@[A-Za-z0-9.\-_]+(?:![A-Za-z0-9._\-]+)?',
                description => 'PBS user (user@realm) or API token (user@realm!token).',
            },
            secret => {
                type => 'string', optional => 1, minLength => 1, maxLength => 512,
                description => 'Password or API token secret. Stored root-only; kept if omitted.',
            },
            'secret-storage' => get_standard_option('pve-storage-id', {
                optional => 1,
                description => 'Use the stored password of this PBS storage (Datacenter -> Storage) instead of an own secret. '
                    . 'The user must match the storage. It is read at every run, so a changed storage password is picked up. '
                    . 'Ignored if secret is given.',
            }),
            fingerprint => {
                type => 'string', optional => 1, pattern => '(?:[0-9A-Fa-f]{2}:){31}[0-9A-Fa-f]{2}',
                description => 'SHA-256 fingerprint of the PBS certificate (needed for self-signed certificates).',
            },
            'backup-id' => {
                type => 'string', optional => 1, maxLength => 64, pattern => '[A-Za-z0-9_][A-Za-z0-9._\-]*',
                description => 'Backup ID (default: node name).',
            },
            paths => {
                type => 'string', maxLength => 8192,
                description => 'Absolute paths to back up, separated by comma or newline. Each path becomes its own archive.',
            },
            excludes => {
                type => 'string', optional => 1, maxLength => 8192,
                description => 'Exclude patterns (pxar match patterns), separated by comma or newline.',
            },
            encrypt => {
                type => 'boolean', optional => 1, default => 0,
                description => 'Encrypt client-side. A key is created on first use (export it!).',
            },
            schedule_enabled => { type => 'boolean', optional => 1, default => 0 },
            notify => {
                type => 'string', enum => ['always', 'failure', 'never'], optional => 1, default => 'failure',
                description => 'Send a PVE notification (Datacenter -> Notifications) after a run.',
            },
            schedule => {
                type => 'string', optional => 1, maxLength => 100,
                description => 'systemd calendar event, e.g. "*-*-* 02:30", "daily", "Sun 03:00".',
            },
            map { ("keep-$_" => { type => 'integer', minimum => 1, maximum => 9999, optional => 1 }) }
                qw(last daily weekly monthly yearly),
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $node = $param->{node};
        _require_root_pam('change the host backup settings');

        my $paths = _hb_parse_list($param->{paths}, $hb_path_re, 'path', 50);
        die "At least one path is required.\n" if !@$paths;
        my $excludes = _hb_parse_list($param->{excludes}, $hb_exclude_re, 'exclude pattern', 50);

        my $cfg = {
            server    => $param->{server},
            port      => int($param->{port} // 8007),
            datastore => $param->{datastore},
            username  => $param->{username},
            paths     => $paths,
            excludes  => $excludes,
            encrypt   => $param->{encrypt} ? 1 : 0,
            schedule_enabled => $param->{schedule_enabled} ? 1 : 0,
            notify    => $param->{notify} // 'failure',
        };
        foreach my $k (qw(namespace fingerprint backup-id schedule)) {
            $cfg->{$k} = $param->{$k} if defined($param->{$k}) && length($param->{$k});
        }
        foreach my $k (qw(last daily weekly monthly yearly)) {
            $cfg->{"keep-$k"} = int($param->{"keep-$k"}) if $param->{"keep-$k"};
        }
        if ($cfg->{schedule_enabled}) {
            die "A schedule is required when the schedule is enabled.\n" if !$cfg->{schedule};
            _hb_validate_schedule($cfg->{schedule});
        }
        if (!defined($param->{secret}) && $param->{'secret-storage'}) {
            my $sid = $param->{'secret-storage'};
            my ($st) = grep { $_->{storage} eq $sid } @{ _hb_pbs_storages() };
            die "'$sid' is not a PBS storage.\n" if !$st;
            die "The user '$cfg->{username}' differs from the user '$st->{username}' of storage '$sid' - "
                . "enter the password for this user or keep the user of the storage.\n"
                if $st->{username} ne $cfg->{username};
            _hb_storage_secret($sid); # dies if no password is stored
            $cfg->{'secret-storage'} = $sid;
        }
        die "No password/token secret stored yet - enter it.\n"
            if !defined($param->{secret}) && !$cfg->{'secret-storage'} && !_hb_get_secret($node);

        my @msg;
        if ($cfg->{encrypt} && !-f _hb_key_file($node)) {
            die "proxmox-backup-client not found.\n" if !-x $PBS_CLIENT;
            # create in tmpfs first (pmxcfs does not support chmod), then copy to /etc/pve/priv
            my $tmp = "/run/pve-homelab-hb-key-$$";
            mkdir($tmp, 0700) or die "mkdir $tmp: $!\n";
            eval {
                run_command([$PBS_CLIENT, 'key', 'create', "$tmp/key", '--kdf', 'none'],
                    outfunc => sub {}, errfunc => sub {}, timeout => 30);
                my $key = file_get_contents("$tmp/key");
                mkdir($PROXY_PRIV_DIR, 0700) if !-d $PROXY_PRIV_DIR;
                PVE::Tools::file_set_contents(_hb_key_file($node), $key, 0600);
            };
            my $err = $@;
            unlink("$tmp/key");
            rmdir($tmp);
            die "Creating the encryption key failed: $err" if $err;
            push @msg, 'encryption key created - export and store it safely (Export key)';
        }

        _hb_save_secret($node, $param->{secret}) if defined($param->{secret});
        _hb_save_config($node, $cfg);
        push @msg, _hb_apply_timer($node, $cfg);

        return { success => 1, message => 'Settings saved, ' . join(', ', @msg) . '.' };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/host-backup-test
# ============================================================
__PACKAGE__->register_method({
    name      => 'host_backup_test',
    path      => 'host-backup-test',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Test the PBS connection with the stored settings (datastore usage).',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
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
        my $node = $param->{node};
        my $cfg = _hb_get_config($node);
        my $out = _hb_client($node, $cfg, ['status', '--output-format', 'json'], timeout => 60);
        my $st = eval { decode_json($out) } // {};
        my $gib = sub { defined($_[0]) ? sprintf('%.1f GiB', $_[0] / 1024**3) : '?' };
        return {
            success => 1,
            total => $st->{total}, used => $st->{used}, avail => $st->{avail},
            message => 'Connected to ' . _hb_repository($cfg) . ': ' . $gib->($st->{avail}) . ' free of ' . $gib->($st->{total}) . '.',
        };
    },
});

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/host-backup-fingerprint
# ============================================================
__PACKAGE__->register_method({
    name      => 'host_backup_fingerprint',
    path      => 'host-backup-fingerprint',
    method    => 'GET',
    proxyto   => 'node',
    description => 'Read the SHA-256 certificate fingerprint of a PBS (compare it with the PBS dashboard before trusting it).',
    permissions => {
        description => 'Only root\@pam.',
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            server => { type => 'string', maxLength => 253, pattern => '(?:[A-Za-z0-9.\-]+|[0-9A-Fa-f:]+)' },
            port => { type => 'integer', minimum => 1, maximum => 65535, optional => 1, default => 8007 },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        _require_root_pam('read PBS certificate fingerprints (part of the host backup settings)');
        require IO::Socket::SSL;
        my $sock = IO::Socket::SSL->new(
            PeerHost => $param->{server},
            PeerPort => $param->{port} // 8007,
            SSL_verify_mode => 0, # we only read the fingerprint, nothing is sent
            Timeout => 10,
        ) or die "Cannot connect to $param->{server}: " . ($IO::Socket::SSL::SSL_ERROR || $!) . "\n";
        my $fp = $sock->get_fingerprint('sha256') // '';
        $sock->close();
        $fp =~ s/^sha256\$//;
        die "Could not read the certificate fingerprint.\n" if $fp !~ /^[0-9a-f]{64}$/i;
        return { fingerprint => join(':', map { uc } ($fp =~ /(..)/g)) };
    },
});

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/host-backup-pbs-storages
# ============================================================
__PACKAGE__->register_method({
    name      => 'host_backup_pbs_storages',
    path      => 'host-backup-pbs-storages',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # checks files in /etc/pve/priv
    description => 'PBS storages of Datacenter -> Storage, to copy their settings into the host backup (no passwords).',
    permissions => {
        description => 'Only root\@pam (part of the host backup settings).',
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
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
        _require_root_pam('list PBS storages for the host backup settings');
        return _hb_pbs_storages();
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/host-backup-run
# ============================================================
__PACKAGE__->register_method({
    name      => 'host_backup_run',
    path      => 'host-backup-run',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Run the host backup now (worker task, also used by the timer). Returns a task UPID.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => { type => 'string' },
    code => sub {
        my ($param) = @_;
        my $node = $param->{node};
        my $rpcenv = PVE::RPCEnvironment::get();
        my $authuser = $rpcenv->get_user();

        my $cfg = _hb_get_config($node);
        die "Host backup is not configured.\n" if !$cfg->{server} || !@{ $cfg->{paths} // [] };
        my $backup_id = _hb_backup_id($node, $cfg);

        my $worker = sub {
            my $upid = shift;
            my $start = time();
            _hb_write_state({ status => 'running', start => $start, upid => $upid });

            my $res = PVE::Tools::lock_file($HB_LOCK_FILE, 10, sub {
                my (@specs, @skipped, @warn);
                foreach my $a (@{ _hb_archive_names($cfg->{paths}) }) {
                    my ($archive, $path) = @$a;
                    if (!-e $path) {
                        print "WARN: $path does not exist - skipped\n";
                        push @skipped, $path;
                        next;
                    }
                    die "$path is not a directory (only directories can be backed up as .pxar).\n" if !-d $path;
                    push @specs, "$archive:$path";
                    print "archive $archive <- $path\n";
                }
                die "None of the configured paths exists.\n" if !@specs;
                push @warn, 'skipped missing ' . join(', ', @skipped) if @skipped;

                my @args = ('backup', @specs, '--backup-type', 'host', '--backup-id', $backup_id,
                    _hb_common_args($cfg), _hb_crypt_args($node, $cfg));
                push @args, '--exclude', $_ foreach @{ $cfg->{excludes} // [] };

                print "repository: " . _hb_repository($cfg) . ($cfg->{namespace} ? ", namespace $cfg->{namespace}" : '') . "\n";
                print "backup-id: $backup_id, encryption: " . ($cfg->{encrypt} ? 'on' : 'off') . "\n\n";

                my $print = sub { print "$_[0]\n"; };
                _hb_client($node, $cfg, \@args, timeout => 6 * 3600, outfunc => $print, errfunc => $print);

                my @keep = map { ("--keep-$_", $cfg->{"keep-$_"}) } grep { $cfg->{"keep-$_"} } qw(last daily weekly monthly yearly);
                if (@keep) {
                    print "\nprune host/$backup_id @keep\n";
                    eval {
                        _hb_client($node, $cfg, ['prune', "host/$backup_id", @keep, _hb_common_args($cfg)],
                            timeout => 600, outfunc => $print, errfunc => $print);
                    };
                    if (my $err = $@) {
                        # backup itself succeeded; the PBS user may lack Datastore.Prune
                        print "WARN: prune failed: $err";
                        push @warn, 'prune failed';
                    }
                }
                return @warn ? join('; ', @warn) : 'ok';
            });
            my $err = $@;

            _hb_write_state({
                status  => $err ? 'error' : ($res eq 'ok' ? 'ok' : 'warning'),
                message => $err ? "$err" : ($res eq 'ok' ? 'Backup finished.' : "Backup finished, $res."),
                start   => $start,
                end     => time(),
                upid    => $upid,
            });
            _hb_notify($node, $cfg, $err ? 'error' : $res, $err, $start, $upid);
            die $err if $err;
            print "\nHost backup finished.\n";
        };

        return $rpcenv->fork_worker('homelabhostbackup', $backup_id, $authuser, $worker);
    },
});

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/host-backup-snapshots
# ============================================================
__PACKAGE__->register_method({
    name      => 'host_backup_snapshots',
    protected => 1, # reads /etc/pve/priv, runs as root in pvedaemon
    path      => 'host-backup-snapshots',
    method    => 'GET',
    proxyto   => 'node',
    description => 'List the host backup snapshots of this node on the PBS.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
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
        my $node = $param->{node};
        my $cfg = _hb_get_config($node);
        return [] if !$cfg->{server};

        my $backup_id = _hb_backup_id($node, $cfg);
        my $out = _hb_client($node, $cfg,
            ['snapshot', 'list', "host/$backup_id", '--output-format', 'json', _hb_common_args($cfg)], timeout => 60);
        my $list = eval { decode_json($out) } // [];
        my $res = [];
        foreach my $s (@$list) {
            next if ref($s) ne 'HASH';
            my @files = map { ref($_) eq 'HASH' ? $_ : { filename => $_ } } @{ $s->{files} // [] };
            my $time = $s->{'backup-time'};
            push @$res, {
                snapshot  => "host/$backup_id/" . strftime('%Y-%m-%dT%H:%M:%SZ', gmtime($time)),
                time      => $time,
                size      => $s->{size},
                protected => $s->{protected} ? 1 : 0,
                comment   => $s->{comment} // '',
                encrypted => (grep { ($_->{'crypt-mode'} // '') eq 'encrypt' } @files) ? 1 : 0,
                archives  => [map { my $f = $_->{filename}; $f =~ s/\.didx$//; $f } grep { $_->{filename} =~ /\.pxar\.didx$/ } @files],
                verified  => (ref($s->{verification}) eq 'HASH') ? ($s->{verification}->{state} // '') : '',
            };
        }
        return [sort { $b->{time} <=> $a->{time} } @$res];
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/host-backup-restore
# ============================================================
__PACKAGE__->register_method({
    name      => 'host_backup_restore',
    path      => 'host-backup-restore',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => "Restore one archive of a snapshot into a new folder below $HB_RESTORE_BASE (never over the live system). Returns a task UPID.",
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            snapshot => {
                type => 'string', maxLength => 200,
                pattern => 'host/[A-Za-z0-9_][A-Za-z0-9._\-]*/\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ',
            },
            archive => { type => 'string', maxLength => 80, pattern => '[A-Za-z0-9_\-]+\.pxar' },
        },
    },
    returns => { type => 'string' },
    code => sub {
        my ($param) = @_;
        my $node = $param->{node};
        my $rpcenv = PVE::RPCEnvironment::get();
        my $authuser = $rpcenv->get_user();
        my $cfg = _hb_get_config($node);

        my ($snap, $archive) = ($param->{snapshot}, $param->{archive});
        (my $stamp = $snap) =~ s!^.*/!!;
        $stamp =~ s/[:]/-/g;
        (my $aname = $archive) =~ s/\.pxar$//;
        my $target = "$HB_RESTORE_BASE/$stamp-$aname";
        die "$target already exists.\n" if -e $target;

        my $worker = sub {
            mkdir($HB_STATE_DIR, 0755) if !-d $HB_STATE_DIR;
            mkdir($HB_RESTORE_BASE, 0700) if !-d $HB_RESTORE_BASE;
            print "restoring $snap $archive -> $target\n";
            my $print = sub { print "$_[0]\n"; };
            # pass the key whenever it exists: older snapshots may be encrypted even if encryption is off now
            my $key = _hb_key_file($node);
            my @crypt = -f $key ? ('--keyfile', $key) : ();
            eval {
                _hb_client($node, $cfg, ['restore', $snap, $archive, $target, _hb_common_args($cfg), @crypt],
                    timeout => 6 * 3600, outfunc => $print, errfunc => $print);
            };
            if (my $err = $@) {
                # remove the partial folder (created by this task, checked not to exist before) so a retry works
                if (-d $target && !-l $target) {
                    require File::Path;
                    my $rm_err;
                    eval { File::Path::remove_tree($target, { safe => 1, error => \$rm_err }); };
                    if ($@ || ($rm_err && @$rm_err) || -e $target) {
                        print "WARN: could not remove the partial folder $target - delete it before retrying\n";
                    } else {
                        print "removed the partial folder $target\n";
                    }
                }
                die $err;
            }
            print "\nRestored to $target - copy what you need from there.\n";
        };
        return $rpcenv->fork_worker('homelabhostrestore', $aname, $authuser, $worker);
    },
});

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/host-backup-key
# ============================================================
__PACKAGE__->register_method({
    name      => 'host_backup_key',
    path      => 'host-backup-key',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1,
    description => 'Export the encryption key (JSON and paper key). Without it encrypted backups cannot be restored.',
    permissions => {
        description => 'Only root\@pam.',
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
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
        _require_root_pam('export the host backup encryption key');
        my $file = _hb_key_file($param->{node});
        die "No encryption key exists for this node.\n" if !-f $file;
        my $paper = '';
        eval {
            run_command([$PBS_CLIENT, 'key', 'paperkey', $file, '--output-format', 'text'],
                outfunc => sub { $paper .= "$_[0]\n"; }, errfunc => sub {}, timeout => 30);
        };
        return { key => file_get_contents($file), paperkey => $paper };
    },
});

# ################################################################
# MODULE: Port Forwarding / NAT
# ################################################################
#
# Port forwards (DNAT) and masquerading (SNAT) for guests on a private bridge,
# e.g. a single root server with one public IP. Rules live in an own nftables
# table 'ip pve_homelab_nat', so they never touch the PVE firewall tables.
#   /etc/pve/homelab-tools/nat/<node>.json     config (per node)
#   /etc/pve-homelab-tools/nat.nft             generated ruleset (node-local)
#   /etc/systemd/system/pve-homelab-nat.service  loads it at boot
#   /etc/sysctl.d/99-pve-homelab-nat.conf      net.ipv4.ip_forward = 1
#   /etc/pve-homelab-tools/routes.sh           routed public IPv4 addresses (host routes to a bridge)
#   /etc/network/if-up.d/hotte-pve-routes      sets them again when the bridge comes up (boot, ifreload)

my $NAT_CONFIG_DIR = "$PROXY_CONFIG_DIR/nat";
my $NAT_LOCAL_DIR = '/etc/pve-homelab-tools';
my $NAT_NFT_FILE = "$NAT_LOCAL_DIR/nat.nft";
my $NAT_TABLE = 'pve_homelab_nat';
my $NAT_UNIT = 'pve-homelab-nat';
my $NAT_SYSCTL = '/etc/sysctl.d/99-pve-homelab-nat.conf';
my $NAT_ROUTES_SH = "$NAT_LOCAL_DIR/routes.sh";
my $NAT_ROUTES_HOOK = '/etc/network/if-up.d/hotte-pve-routes';
my $NAT_ROUTE_PROTO = 201; # marks our routes ('ip route show proto 201')
my $NFT = '/usr/sbin/nft';

my $NAT_PRESETS = {
    web       => { name => 'Web (80 + 443)', rules => [['tcp', '80', ''], ['tcp', '443', '']] },
    ssh       => { name => 'SSH on 2222 -> 22', rules => [['tcp', '2222', '22']] },
    wireguard => { name => 'WireGuard (51820/udp)', rules => [['udp', '51820', '']] },
    plex      => { name => 'Plex (32400)', rules => [['tcp', '32400', '']] },
    minecraft => { name => 'Minecraft (25565)', rules => [['tcp', '25565', '']] },
};

my $nat_iface_re = qr/^[A-Za-z][A-Za-z0-9_.\-]{0,14}$/;

# TCP ports of the host itself (management), never forwarded away on the uplink without 'force'
my $NAT_CRITICAL_PORTS = [
    [22, 22, 'SSH'], [8006, 8006, 'PVE web GUI'], [3128, 3128, 'SPICE proxy'],
    [5900, 5999, 'VNC console'], [60000, 60050, 'migration'],
];
my $nat_port_re = qr/^(\d{1,5})(?:[-:](\d{1,5}))?$/;
my $nat_comment_re = qr/^[A-Za-z0-9 _.,:()\/+\-]{0,64}$/;

sub _nat_config_file { return "$NAT_CONFIG_DIR/$_[0].json"; }

sub _nat_get_config {
    my ($node) = @_;
    my $f = _nat_config_file($node);
    my $cfg = -f $f ? eval { decode_json(file_get_contents($f)) } : undef;
    $cfg = {} if ref($cfg) ne 'HASH';
    $cfg->{forwards} //= [];
    $cfg->{masquerade} //= [];
    $cfg->{onetoone} = [] if ref($cfg->{onetoone}) ne 'ARRAY';
    $cfg->{routes} = [] if ref($cfg->{routes}) ne 'ARRAY';
    $cfg->{options} = {} if ref($cfg->{options}) ne 'HASH';
    return $cfg;
}

sub _nat_save_config {
    my ($node, $cfg) = @_;
    mkdir($PROXY_CONFIG_DIR, 0755) if !-d $PROXY_CONFIG_DIR;
    mkdir($NAT_CONFIG_DIR, 0755) if !-d $NAT_CONFIG_DIR;
    PVE::Tools::file_set_contents(_nat_config_file($node), JSON->new->canonical->pretty->encode($cfg));
}

# Read-modify-write of the node's NAT config, then apply it
sub _nat_update {
    my ($node, $code) = @_;
    my $res = PVE::Cluster::cfs_lock_domain($PROXY_LOCK_DOMAIN, 10, sub {
        my $cfg = _nat_get_config($node);
        my $r = $code->($cfg);
        _nat_apply($cfg); # validates with 'nft -c' first; config is only saved if it applies
        _nat_save_config($node, $cfg);
        return $r;
    });
    die $@ if $@;
    return $res;
}

sub _nat_parse_ports {
    my ($str, $what) = @_;
    my ($p1, $p2) = ($str // '') =~ $nat_port_re or die "Invalid $what '$str'.\n";
    foreach my $p ($p1, $p2 // $p1) { die "Invalid $what '$str'.\n" if $p < 1 || $p > 65535; }
    die "Invalid $what range '$str'.\n" if defined($p2) && $p2 <= $p1;
    return defined($p2) ? int($p1) . '-' . int($p2) : int($p1) . '';
}

sub _nat_check_ipv4 {
    my ($ip, $cidr) = @_;
    my ($addr, $len) = split('/', $ip // '', 2);
    die "Invalid IPv4 address '$ip'.\n"
        if !defined($addr) || $addr !~ /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/
            || grep { $_ > 255 } ($1, $2, $3, $4);
    if ($cidr) {
        die "Network '$ip' needs a prefix length, e.g. 10.10.10.0/24.\n" if !defined($len);
        die "Invalid prefix length in '$ip'.\n" if $len !~ /^\d{1,2}$/ || $len > 32;
    } elsif (defined($len)) {
        die "'$ip' must be a single address.\n";
    }
    return $ip;
}

# Allowed source addresses of a forward (IPv4 hosts or networks, the NAT table is IPv4 only).
# Empty = from everywhere. Networks are normalised to their network address (nft refuses host bits).
sub _nat_parse_sources {
    my ($text) = @_;
    my (@out, %seen);
    foreach my $item (@{ _proxy_parse_allow($text) }) {
        die "Source '$item' is IPv6; port forwards are IPv4 only.\n" if $item =~ /:/;
        my ($ip, $len) = split('/', $item, 2);
        if (defined($len) && $len < 32) {
            my $mask = $len ? (0xffffffff << (32 - $len)) & 0xffffffff : 0;
            $ip = join('.', unpack('C4', pack('N', unpack('N', inet_pton(AF_INET, $ip)) & $mask)));
            $item = "$ip/$len";
        } else {
            $item = $ip;
        }
        push @out, $item if !$seen{$item}++;
    }
    return \@out;
}

# nft match for the sources of a forward; the values come from the JSON config and end up in
# the ruleset file, so they are checked again here.
sub _nat_saddr_match {
    my ($f) = @_;
    my $src = ref($f->{sources}) eq 'ARRAY' ? $f->{sources} : [];
    return '' if !@$src;
    foreach my $item (@$src) {
        die "Invalid source '$item' in port forward $f->{id}.\n" if "$item" !~ m!^\d{1,3}(?:\.\d{1,3}){3}(?:/\d{1,2})?\z!;
    }
    return ' ip saddr { ' . join(', ', @$src) . ' }';
}

# ---- Port forwards outside the plugin (read-only) ----
# DNAT rules of iptables (legacy and nft backend, IPv4) and of native nftables tables other than
# ours, e.g. 'post-up iptables -t nat ...' lines in /etc/network/interfaces. Two DNAT rules for the
# same port hook into prerouting at the same priority: only one of them takes effect and which one
# is not predictable, so the plugin warns about overlaps. Never dies.
# Returns { rules => [...], errors => [...] }, each rule:
#   { source, iface ('' = any), proto ('tcp'|'udp'|'both'|'' = any), dports ([[lo, hi], ...], empty = any),
#     dport (text), to (target), rule (original rule / location) }
sub _nat_external_rules {
    my (@rules, @errors, %seen);
    my $add = sub {
        my ($r) = @_;
        $r->{dport} = join(',', map { $_->[0] == $_->[1] ? $_->[0] : "$_->[0]-$_->[1]" } @{ $r->{dports} });
        return if $seen{ join('|', $r->{iface}, $r->{proto}, $r->{dport}, $r->{to}) }++;
        push @rules, $r;
    };

    # iptables-*-save without '-t': dumps only existing tables (does not load the nat module)
    foreach my $c (['iptables-legacy', '/usr/sbin/iptables-legacy-save'], ['iptables-nft', '/usr/sbin/iptables-nft-save']) {
        my ($src, $bin) = @$c;
        next if !-x $bin;
        my $out = '';
        eval { run_command([$bin], outfunc => sub { $out .= "$_[0]\n"; }, errfunc => sub {}, timeout => 10); };
        if (my $e = $@) {
            push @errors, "$src: $e";
            next;
        }
        my $table = '';
        foreach my $line (split(/\n/, $out)) {
            if ($line =~ /^\*(\S+)/) { $table = $1; next; }
            next if $table ne 'nat' || $line !~ /^-A (\S+) .*-j DNAT\b/;
            next if $1 eq 'OUTPUT'; # locally generated traffic only
            $add->(_nat_parse_iptables_dnat($line, $src));
        }
    }

    if (-x $NFT) {
        my $out = '';
        eval { run_command([$NFT, '-j', 'list', 'ruleset'], outfunc => sub { $out .= $_[0]; }, errfunc => sub {}, timeout => 10); };
        my $d = $@ ? undef : eval { decode_json($out) };
        if (ref($d) ne 'HASH' || ref($d->{nftables}) ne 'ARRAY') {
            push @errors, 'nftables: ruleset not readable' . ($@ ? ": $@" : '');
        } else {
            my %output_chain;
            foreach my $o (@{ $d->{nftables} }) {
                my $c = ref($o) eq 'HASH' ? $o->{chain} : undef;
                $output_chain{"$c->{family} $c->{table} $c->{name}"} = 1 if ref($c) eq 'HASH' && ($c->{hook} // '') eq 'output';
            }
            foreach my $o (@{ $d->{nftables} }) {
                my $ru = ref($o) eq 'HASH' ? $o->{rule} : undef;
                next if ref($ru) ne 'HASH' || ref($ru->{expr}) ne 'ARRAY';
                my ($fam, $tab, $chain) = map { $_ // '' } @$ru{qw(family table chain)};
                next if ($fam eq 'ip' && $tab eq $NAT_TABLE) || $output_chain{"$fam $tab $chain"};
                my @expr = grep { ref($_) eq 'HASH' } @{ $ru->{expr} };
                my ($dnat) = map { $_->{dnat} } grep { $_->{dnat} } @expr;
                next if ref($dnat) ne 'HASH';
                next if grep { $_->{xt} } @expr; # iptables-nft compat rule: read via iptables-nft-save
                my $r = { source => "nftables $fam $tab", iface => '', proto => '', dports => [], to => '' };
                foreach my $e (@expr) {
                    my $m = $e->{match};
                    next if ref($m) ne 'HASH' || ref($m->{left}) ne 'HASH' || ($m->{op} // '==') !~ /^(?:==|in)$/;
                    my ($l, $rv) = ($m->{left}, $m->{right});
                    my $key = ref($l->{meta}) eq 'HASH' ? ($l->{meta}->{key} // '') : '';
                    my $pl = ref($l->{payload}) eq 'HASH' ? $l->{payload} : {};
                    if ($key eq 'iifname' && defined($rv) && !ref($rv)) {
                        $r->{iface} = $rv;
                    } elsif ($key eq 'l4proto' || (($pl->{protocol} // '') eq 'ip' && ($pl->{field} // '') eq 'protocol')) {
                        $r->{proto} = _nat_nft_proto($rv);
                    } elsif (($pl->{field} // '') eq 'dport') {
                        $r->{proto} ||= $pl->{protocol} if ($pl->{protocol} // '') =~ /^(?:tcp|udp)$/;
                        push @{ $r->{dports} }, _nat_nft_ports($rv);
                    }
                }
                my ($addr, $port) = ($dnat->{addr}, $dnat->{port});
                $r->{to} = (defined($addr) && !ref($addr) ? $addr : '?') . (defined($port) && !ref($port) ? ":$port" : '');
                $r->{rule} = "$r->{source} chain $chain handle " . ($ru->{handle} // '?')
                    . (defined($ru->{comment}) ? " comment \"$ru->{comment}\"" : '');
                $add->($r);
            }
        }
    }
    return { rules => \@rules, errors => \@errors };
}

# One '-A ... -j DNAT' line of iptables-save. Negated matches ('! -i x') count as "any".
sub _nat_parse_iptables_dnat {
    my ($line, $src) = @_;
    my $r = { source => $src, iface => '', proto => '', dports => [], to => '', rule => $line };
    my @t = split(/\s+/, $line);
    my $neg = 0;
    for (my $i = 0; $i < @t; $i++) {
        my ($o, $v) = ($t[$i], $t[$i + 1] // '');
        if ($o eq '!') { $neg = 1; next; }
        if ($o eq '-i' || $o eq '--in-interface') { $r->{iface} = $v if !$neg; $i++; }
        elsif ($o eq '-p' || $o eq '--protocol') { $r->{proto} = lc($v) if !$neg && $v =~ /^(?:tcp|udp)$/i; $i++; }
        elsif ($o eq '--dport' || $o eq '--destination-port') { push @{ $r->{dports} }, _nat_port_range($v) if !$neg; $i++; }
        elsif ($o eq '--dports' || $o eq '--destination-ports') {
            push @{ $r->{dports} }, map { _nat_port_range($_) } split(/,/, $v) if !$neg;
            $i++;
        }
        elsif ($o eq '--to-destination') { $r->{to} = $v; $i++; }
        $neg = 0;
    }
    return $r;
}

# "80" / "80:90" / "80-90" -> ([80, 90]); anything else -> ()
sub _nat_port_range {
    my ($v) = @_;
    return () if ($v // '') !~ /^(\d{1,5})(?:[:-](\d{1,5}))?$/;
    return ([int($1), int($2 // $1)]);
}

# nftables JSON values for ports: 80, {"range": [80, 90]}, {"set": [...]}
sub _nat_nft_ports {
    my ($v) = @_;
    return ([int($v), int($v)]) if defined($v) && !ref($v) && $v =~ /^\d{1,5}$/;
    return () if ref($v) ne 'HASH';
    return ([int($v->{range}->[0]), int($v->{range}->[1])])
        if ref($v->{range}) eq 'ARRAY' && "@{ $v->{range} }" =~ /^\d{1,5} \d{1,5}$/;
    return map { _nat_nft_ports($_) } @{ $v->{set} } if ref($v->{set}) eq 'ARRAY';
    return ();
}

sub _nat_nft_proto {
    my ($v) = @_;
    return $v if defined($v) && !ref($v) && $v =~ /^(?:tcp|udp)$/;
    if (ref($v) eq 'HASH' && ref($v->{set}) eq 'ARRAY') {
        my %p = map { $_ => 1 } grep { !ref($_) } @{ $v->{set} };
        return 'both' if $p{tcp} && $p{udp};
        return $p{tcp} ? 'tcp' : $p{udp} ? 'udp' : '';
    }
    return '';
}

# External rules that catch (part of) $proto/$dport ("80" or "80-90") arriving on $iface.
sub _nat_external_conflicts {
    my ($ext, $iface, $proto, $dport) = @_;
    my ($lo, $hi) = split('-', $dport);
    $hi //= $lo;
    my @hits;
    foreach my $r (@$ext) {
        my $if_ok = $r->{iface} eq '' || $r->{iface} eq $iface
            || ($r->{iface} =~ /^(.*)[+*]$/ && index($iface, $1) == 0);
        my $pr_ok = $r->{proto} eq '' || $r->{proto} eq 'both' || $proto eq 'both' || $r->{proto} eq $proto;
        my $po_ok = !@{ $r->{dports} } || grep { $_->[0] <= $hi && $_->[1] >= $lo } @{ $r->{dports} };
        push @hits, $r if $if_ok && $pr_ok && $po_ok;
    }
    return \@hits;
}

sub _nat_external_text {
    my ($r) = @_;
    return "$r->{source}: " . ($r->{iface} || 'any interface') . ' ' . ($r->{proto} || 'any')
        . '/' . ($r->{dport} || 'any port') . " -> $r->{to}";
}

# Texts of the external rules overlapping any of @$rules ({ proto, dport }) on $iface (deduplicated).
sub _nat_external_overlaps {
    my ($iface, $rules) = @_;
    my $ext = _nat_external_rules()->{rules};
    my (%seen, @list);
    foreach my $r (@$rules) {
        foreach my $hit (@{ _nat_external_conflicts($ext, $iface, $r->{proto}, $r->{dport}) }) {
            my $t = _nat_external_text($hit);
            push @list, $t if !$seen{$t}++;
        }
    }
    return \@list;
}

# ---- IPv4 routes outside the plugin (read-only) ----
# Routes of the host that neither the kernel set for an interface network nor the plugin itself
# (proto $NAT_ROUTE_PROTO), e.g. 'up ip route add 203.0.113.8/29 dev vmbr1' in
# /etc/network/interfaces. Only the current state: a route of an interface that is down is missing.
# Never dies. Returns { routes => [{ dst, dev, via, proto, table }], error => '' }.
my $NAT_EXT_ROUTES_MAX = 200;
sub _nat_external_routes {
    my $json = '';
    eval { run_command(['ip', '-j', '-4', 'route', 'show', 'table', 'all'], outfunc => sub { $json .= $_[0]; }, timeout => 10); };
    return { routes => [], error => "ip route: $@" } if $@;
    my $cur = eval { decode_json($json) };
    return { routes => [], error => 'ip route: unreadable output' } if ref($cur) ne 'ARRAY';
    my (@list, %seen);
    my $text = sub { my $v = shift // ''; return $v =~ /^([\w.:\/@-]{1,64})$/ ? $1 : ''; };
    foreach my $r (@$cur) {
        next if ref($r) ne 'HASH';
        next if ($r->{type} // 'unicast') ne 'unicast';
        my $proto = $text->($r->{protocol}) || 'boot'; # 'ip -j' leaves out the default 'proto boot'
        next if $proto eq 'kernel' || $proto eq "$NAT_ROUTE_PROTO";
        my $table = $text->($r->{table}) || 'main';
        next if $table eq 'local';
        next if ($r->{dst} // '') !~ m!^(\d{1,3}(?:\.\d{1,3}){3})(?:/(\d{1,2}))?$!;
        my $dst = defined($2) ? "$1/$2" : "$1/32";
        next if $dst =~ m!/0$!;
        my $e = { dst => $dst, dev => $text->($r->{dev}), via => $text->($r->{gateway}), proto => $proto, table => $table };
        next if $seen{ join('|', @$e{qw(dst dev via table)}) }++;
        push @list, $e;
        last if @list >= $NAT_EXT_ROUTES_MAX;
    }
    return { routes => \@list, error => '' };
}

sub _nat_route_text {
    my ($r) = @_;
    return $r->{dst} . ($r->{via} ? " via $r->{via}" : '') . ($r->{dev} ? " dev $r->{dev}" : '')
        . ($r->{table} ne 'main' ? " table $r->{table}" : '') . ($r->{proto} ? " proto $r->{proto}" : '');
}

# 1:1 NAT entries as they end up in the ruleset; the values come from the JSON config, so they are
# checked again here.
sub _nat_onetoone_list {
    my ($cfg) = @_;
    my @list;
    foreach my $o (@{ $cfg->{onetoone} // [] }) {
        next if ref($o) ne 'HASH' || (defined($o->{enabled}) && !$o->{enabled});
        foreach my $k (qw(public_ip to_ip)) {
            die "Invalid address in 1:1 NAT entry $o->{id}.\n" if ($o->{$k} // '') !~ /^\d{1,3}(?:\.\d{1,3}){3}\z/;
        }
        die "Invalid interface in 1:1 NAT entry $o->{id}.\n" if ($o->{iface} // '') !~ $nat_iface_re;
        die "Invalid id in 1:1 NAT entry.\n" if ($o->{id} // '') !~ /^\d{1,6}\z/;
        push @list, $o;
    }
    return \@list;
}

# Routed addresses as they end up in routes.sh; the values come from the JSON config, so they are
# checked again here.
sub _nat_route_list {
    my ($cfg) = @_;
    my @list;
    foreach my $r (@{ $cfg->{routes} // [] }) {
        next if ref($r) ne 'HASH' || (defined($r->{enabled}) && !$r->{enabled});
        die "Invalid network in routed entry $r->{id}.\n"
            if ($r->{cidr} // '') !~ m!^\d{1,3}(?:\.\d{1,3}){3}/(\d{1,2})\z! || $1 < 24 || $1 > 32;
        die "Invalid interface in routed entry $r->{id}.\n" if ($r->{dev} // '') !~ $nat_iface_re;
        die "Invalid id in routed entry.\n" if ($r->{id} // '') !~ /^\d{1,6}\z/;
        push @list, $r;
    }
    return \@list;
}

# IPv4 'a.b.c.d[/len]' -> [first, last] as integers
sub _ipv4_range {
    my ($cidr) = @_;
    my ($ip, $len) = split('/', $cidr, 2);
    $len //= 32;
    my $n = inet_pton(AF_INET, $ip // '') or return undef;
    my $mask = $len ? (0xffffffff << (32 - $len)) & 0xffffffff : 0;
    my $first = unpack('N', $n) & $mask;
    return [$first, $first + 2 ** (32 - $len) - 1];
}

sub _ipv4_overlap {
    my ($a, $b) = @_;
    my ($ra, $rb) = (_ipv4_range($a), _ipv4_range($b));
    return 0 if !$ra || !$rb;
    return $ra->[0] <= $rb->[1] && $rb->[0] <= $ra->[1] ? 1 : 0;
}

# Shell script that sets the routes: without argument all of them (and removes our stale ones),
# with an interface name only those via that interface (if-up hook).
sub _nat_routes_script {
    my ($routes) = @_;
    my @want = map { my $c = $_->{cidr}; $c =~ s!/32$!!; "$c\@$_->{dev}" } @$routes;
    my @s = (
        '#!/bin/sh',
        '# generated by Hotte Lab Tools for Proxmox VE (routed public addresses) - do not edit',
        '# usage: routes.sh [interface]  (without: all routes, removes stale ones)',
        'IF="$1"',
        'case "$IF" in --all|-a) IF="" ;; esac',
        'RC=0',
        'WANT=" ' . join(' ', @want) . ' "',
        'add() {',
        '    [ -z "$IF" ] || [ "$IF" = "$2" ] || return 0',
        '    [ -e "/sys/class/net/$2" ] || return 0',
        "    ip -4 route replace \"\$1\" dev \"\$2\" proto $NAT_ROUTE_PROTO || { echo \"route \$1 dev \$2 failed\" >&2; RC=1; }",
        '}',
    );
    push @s, "add $_->{cidr} $_->{dev}" foreach @$routes;
    push @s,
        'if [ -z "$IF" ]; then',
        "    ip -4 -o route show proto $NAT_ROUTE_PROTO | while read -r NET _ DEV _; do",
        '        case "$WANT" in *" $NET@$DEV "*) ;; *) ip -4 route del "$NET" dev "$DEV" proto ' . $NAT_ROUTE_PROTO . ' ;; esac',
        '    done',
        'fi',
        'exit $RC', '';
    return join("\n", @s);
}

sub _nat_apply_routes {
    my ($cfg) = @_;
    my $routes = _nat_route_list($cfg);
    return if !@$routes && !-f $NAT_ROUTES_SH;
    mkdir($NAT_LOCAL_DIR, 0755) if !-d $NAT_LOCAL_DIR;
    PVE::Tools::file_set_contents($NAT_ROUTES_SH, _nat_routes_script($routes), 0755);
    if (@$routes && !-f $NAT_ROUTES_HOOK) {
        PVE::Tools::file_set_contents($NAT_ROUTES_HOOK, join("\n",
            '#!/bin/sh',
            '# generated by Hotte Lab Tools for Proxmox VE: routed public addresses when an interface comes up',
            "[ -x $NAT_ROUTES_SH ] || exit 0",
            "$NAT_ROUTES_SH \"\$IFACE\" || true",
            'exit 0', ''), 0755);
    }
    my $err = '';
    eval { run_command(['/bin/sh', $NAT_ROUTES_SH], errfunc => sub { $err .= "$_[0]\n"; }, outfunc => sub {}, timeout => 30); };
    my $fail = $@;
    unlink($NAT_ROUTES_SH) if !@$routes;
    die "Setting the routes failed: " . ($err || $fail) if $fail;
}

sub _nat_ruleset {
    my ($cfg, $hairpin_ips) = @_;
    my $q = sub { my $c = shift // ''; $c =~ s/"//g; return qq("$c"); };
    my @pre;
    my @post1;
    # 1:1 NAT first: the port forwards match the incoming interface without a destination address
    # and would otherwise catch traffic to the additional address as well.
    my $one = _nat_onetoone_list($cfg);
    foreach my $o (@$one) {
        my $c = join(' ', grep { length } ('1to1', $o->{id}, $o->{comment}));
        push @pre, "        iifname " . $q->($o->{iface}) . " ip daddr $o->{public_ip} dnat to $o->{to_ip}"
            . " comment " . $q->($c);
        push @post1, "        ip saddr $o->{to_ip} oifname " . $q->($o->{iface}) . " snat to $o->{public_ip}"
            . " comment " . $q->("1to1-snat $o->{id}");
    }
    if ($cfg->{options}->{hairpin}) {
        foreach my $o (@$one) {
            push @pre, "        iifname != " . $q->($o->{iface}) . " ip daddr $o->{public_ip} dnat to $o->{to_ip}"
                . " comment " . $q->("1to1-hairpin $o->{id}");
        }
    }
    foreach my $f (@{ $cfg->{forwards} }) {
        next if defined($f->{enabled}) && !$f->{enabled};
        my $l4 = $f->{proto} eq 'both' ? 'meta l4proto { tcp, udp }' : "meta l4proto $f->{proto}";
        my $to = $f->{to_ip} . ($f->{to_port} ? ":$f->{to_port}" : '');
        push @pre, "        iifname " . $q->($f->{iface}) . _nat_saddr_match($f) . " $l4 th dport $f->{dport} dnat to $to"
            . " comment " . $q->(join(' ', grep { length } ('fwd', $f->{id}, $f->{comment})));
    }
    my @post = @post1; # 1:1 SNAT before the masquerade of the guest network
    foreach my $m (@{ $cfg->{masquerade} }) {
        push @post, "        ip saddr $m->{source} oifname " . $q->($m->{oif}) . " masquerade"
            . " comment " . $q->(join(' ', grep { length } ('masq', $m->{id}, $m->{comment})));
    }

    # Hairpin NAT: guests reach forwarded services via the public IP of the
    # incoming interface. Only the explicit public addresses are matched, so
    # traffic to the host's private bridge IP (e.g. ACME pass-through) is untouched.
    if ($cfg->{options}->{hairpin}) {
        my $pub = $hairpin_ips // {};
        foreach my $f (@{ $cfg->{forwards} }) {
            next if defined($f->{enabled}) && !$f->{enabled};
            my @ips = @{ $pub->{ $f->{iface} } // [] };
            next if !@ips;
            my $l4 = $f->{proto} eq 'both' ? 'meta l4proto { tcp, udp }' : "meta l4proto $f->{proto}";
            my $to = $f->{to_ip} . ($f->{to_port} ? ":$f->{to_port}" : '');
            push @pre, "        iifname != " . $q->($f->{iface}) . " ip daddr { " . join(', ', @ips) . " } $l4"
                . " th dport $f->{dport} dnat to $to comment " . $q->("hairpin $f->{id}");
        }
        foreach my $m (@{ $cfg->{masquerade} }) {
            push @post, "        ct status dnat ip saddr $m->{source} ip daddr $m->{source} masquerade"
                . " comment " . $q->("hairpin $m->{id}");
        }
    }
    return join("\n",
        "# generated by Hotte Lab Tools for Proxmox VE - edit in the GUI (Node -> Port Forwarding)",
        "table ip $NAT_TABLE {}",
        "delete table ip $NAT_TABLE",
        "table ip $NAT_TABLE {",
        "    chain prerouting {",
        "        type nat hook prerouting priority dstnat; policy accept;",
        @pre,
        "    }",
        "    chain postrouting {",
        "        type nat hook postrouting priority srcnat; policy accept;",
        @post,
        "    }",
        "}", "");
}

# IPv6 forwarding (routed IPv6 for guests, no NAT). accept_ra=2 on the uplink keeps
# SLAAC/router advertisements working although the host now forwards.
my $NAT_SYSCTL6 = '/etc/sysctl.d/99-pve-homelab-ipv6.conf';

sub _nat_apply_ipv6 {
    my ($cfg) = @_;
    my $on = $cfg->{options}->{ipv6_forward} ? 1 : 0;
    my $uplink = $cfg->{options}->{ipv6_uplink} // '';
    # value from a JSON file (tainted) that ends up in a sysctl argument
    $uplink = _untaint_re($uplink, qr/[A-Za-z][A-Za-z0-9_.\-]{0,14}/, 'IPv6 uplink interface') if $uplink ne '';
    if ($on) {
        my $txt = "# generated by Hotte Lab Tools for Proxmox VE (Port Forwarding -> IPv6)\n"
            . "net.ipv6.conf.all.forwarding = 1\n";
        $txt .= "net.ipv6.conf.$uplink.accept_ra = 2\n" if $uplink ne '';
        PVE::Tools::file_set_contents($NAT_SYSCTL6, $txt);
        run_command(['sysctl', '-q', '-w', "net.ipv6.conf.$uplink.accept_ra=2"], timeout => 10, noerr => 1)
            if $uplink ne '';
        run_command(['sysctl', '-q', '-w', 'net.ipv6.conf.all.forwarding=1'], timeout => 10);
    } elsif (-f $NAT_SYSCTL6) {
        unlink($NAT_SYSCTL6);
        run_command(['sysctl', '-q', '-w', 'net.ipv6.conf.all.forwarding=0'], timeout => 10);
    }
}

sub _nat_apply {
    my ($cfg) = @_;
    _nat_apply_ipv6($cfg);
    die "nftables is not installed (apt install nftables).\n" if !-x $NFT;
    my $active = @{ $cfg->{forwards} } || @{ $cfg->{masquerade} } || @{ $cfg->{onetoone} // [] }
        || @{ $cfg->{routes} // [] };
    my $unit = "/etc/systemd/system/$NAT_UNIT.service";

    if (!$active) {
        run_command(['systemctl', 'disable', '--now', "$NAT_UNIT.service"], noerr => 1, timeout => 30) if -f $unit;
        run_command([$NFT, 'delete', 'table', 'ip', $NAT_TABLE], noerr => 1, outfunc => sub {}, errfunc => sub {}, timeout => 10);
        unlink($NAT_NFT_FILE);
        _nat_apply_routes($cfg);
        return;
    }

    mkdir($NAT_LOCAL_DIR, 0755) if !-d $NAT_LOCAL_DIR;
    my $tmp = "$NAT_NFT_FILE.new";
    my $pub = {};
    if ($cfg->{options}->{hairpin}) {
        foreach my $i (@{ _host_ipv4_ifaces() }) {
            $pub->{ $i->{name} } = [map { (split('/', $_))[0] } @{ $i->{ips} }];
        }
    }
    PVE::Tools::file_set_contents($tmp, _nat_ruleset($cfg, $pub));
    my $err = '';
    eval { run_command([$NFT, '-c', '-f', $tmp], errfunc => sub { $err .= "$_[0]\n"; }, outfunc => sub {}, timeout => 20); };
    if ($@) {
        unlink($tmp);
        die "nftables rejected the generated rules: " . ($err || $@);
    }
    rename($tmp, $NAT_NFT_FILE) or die "rename $tmp: $!\n";

    if (!-f $NAT_SYSCTL) {
        PVE::Tools::file_set_contents($NAT_SYSCTL,
            "# generated by Hotte Lab Tools for Proxmox VE (Port Forwarding)\nnet.ipv4.ip_forward = 1\n");
    }
    run_command(['sysctl', '-q', '-w', 'net.ipv4.ip_forward=1'], timeout => 10);

    PVE::Tools::file_set_contents($unit, <<"UNIT") if !-f $unit;
# generated by Hotte Lab Tools for Proxmox VE (Port Forwarding)
[Unit]
Description=Hotte Lab Tools: port forwarding / NAT rules
After=network-pre.target
Before=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$NFT -f $NAT_NFT_FILE
ExecReload=$NFT -f $NAT_NFT_FILE
ExecStop=-$NFT delete table ip $NAT_TABLE

[Install]
WantedBy=multi-user.target
UNIT
    run_command(['systemctl', 'daemon-reload'], timeout => 30);
    run_command(['systemctl', 'enable', "$NAT_UNIT.service"], outfunc => sub {}, errfunc => sub {}, timeout => 30);
    run_command(['systemctl', 'restart', "$NAT_UNIT.service"], timeout => 30);
    _nat_apply_routes($cfg);
}

sub _nat_next_id {
    my ($list) = @_;
    my $max = 0;
    foreach (@$list) { $max = $_->{id} if $_->{id} > $max; }
    return $max + 1;
}

# Host interfaces with IPv4 addresses ({ name, ips, default_route })
sub _host_ipv4_ifaces {
    my $json = '';
    eval { run_command(['ip', '-j', '-4', 'addr', 'show'], outfunc => sub { $json .= $_[0]; }, timeout => 10); };
    my $list = eval { decode_json($json) } // [];
    my $route = '';
    eval { run_command(['ip', '-j', '-4', 'route', 'show', 'default'], outfunc => sub { $route .= $_[0]; }, timeout => 10); };
    my $def = eval { decode_json($route) } // [];
    my $defdev = (ref($def) eq 'ARRAY' && @$def) ? ($def->[0]->{dev} // '') : '';
    my $res = [];
    foreach my $i (@$list) {
        next if ref($i) ne 'HASH' || ($i->{ifname} // '') eq 'lo';
        my @ips = map { "$_->{local}/$_->{prefixlen}" } grep { ($_->{family} // '') eq 'inet' } @{ $i->{addr_info} // [] };
        next if !@ips;
        push @$res, { name => $i->{ifname}, ips => \@ips, default_route => $i->{ifname} eq $defdev ? 1 : 0 };
    }
    return $res;
}

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/nat-status
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_status',
    path      => 'nat-status',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # nft needs root
    description => 'Port forwards and masquerade rules of this node, applied state and host interfaces.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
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
        my $cfg = _nat_get_config($param->{node});

        my $applied = 0;
        if (-x $NFT) {
            eval {
                run_command([$NFT, 'list', 'table', 'ip', $NAT_TABLE], outfunc => sub {}, errfunc => sub {}, timeout => 10);
                $applied = 1;
            };
        }
        my $fwd = PVE::Tools::file_read_firstline('/proc/sys/net/ipv4/ip_forward') // '0';
        my $ext = _nat_external_rules();
        my $ext_routes = _nat_external_routes();

        return {
            external     => [map { my %r = %$_; delete $r{dports}; \%r } @{ $ext->{rules} }],
            external_errors => $ext->{errors},
            external_routes => $ext_routes->{routes},
            external_routes_error => $ext_routes->{error},
            forwards     => $cfg->{forwards},
            masquerade   => $cfg->{masquerade},
            onetoone     => $cfg->{onetoone},
            routes       => _nat_routes_status($cfg),
            applied      => $applied,
            nft_installed => -x $NFT ? 1 : 0,
            ip_forward   => $fwd eq '1' ? 1 : 0,
            interfaces   => _host_ipv4_ifaces(),
            presets      => [map { { id => $_, name => $NAT_PRESETS->{$_}->{name} } } sort keys %$NAT_PRESETS],
            hairpin      => $cfg->{options}->{hairpin} ? 1 : 0,
            ipv6_forward => $cfg->{options}->{ipv6_forward} ? 1 : 0,
            ipv6_uplink  => $cfg->{options}->{ipv6_uplink} // '',
            ipv6_forward_active =>
                (PVE::Tools::file_read_firstline('/proc/sys/net/ipv6/conf/all/forwarding') // '0') eq '1' ? 1 : 0,
        };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/nat-forward
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_forward_add',
    path      => 'nat-forward',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Add a port forward (or all forwards of a preset) to a guest IP and apply the rules.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            preset => { type => 'string', enum => [sort keys %$NAT_PRESETS], optional => 1,
                description => 'Use the ports of a preset instead of proto/dport/to_port.' },
            iface => { type => 'string', maxLength => 15, description => 'Incoming interface (public side, e.g. vmbr0).' },
            proto => { type => 'string', enum => ['tcp', 'udp', 'both'], optional => 1, default => 'tcp' },
            dport => { type => 'string', optional => 1, maxLength => 11, description => 'Public port or range (80, 60000-60010).' },
            to_ip => { type => 'string', maxLength => 15, description => 'Target guest IPv4.' },
            to_port => { type => 'integer', minimum => 1, maximum => 65535, optional => 1,
                description => 'Target port (default: same as public port).' },
            comment => { type => 'string', optional => 1, maxLength => 64 },
            sources => { type => 'string', optional => 1, maxLength => 1024,
                description => 'Allowed source IPv4 addresses/networks, comma or space separated (max. 32). '
                    . 'Empty: from everywhere. Hairpin access from internal networks is not restricted.' },
            preview => { type => 'boolean', optional => 1, default => 0,
                description => 'Only return the nftables rules that would be added, change nothing.' },
            force => { type => 'boolean', optional => 1, default => 0,
                description => 'Allow forwarding management ports (22, 8006, 3128, 5900-5999, 60000-60050) on the uplink.' },
            ignore_external => { type => 'boolean', optional => 1, default => 0,
                description => 'Add the forward although a DNAT rule outside the plugin (iptables, other nftables tables) '
                    . 'catches the same port; only one of them takes effect.' },
            rollback => { type => 'integer', minimum => 0, maximum => 600, optional => 1, default => 0,
                description => 'Revert automatically after this many seconds (30-600) unless confirmed with safe-confirm. '
                    . '0 = no rollback.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        die "Invalid interface '$param->{iface}'.\n" if $param->{iface} !~ $nat_iface_re;
        _nat_check_ipv4($param->{to_ip}, 0);
        my $comment = $param->{comment} // '';
        die "Comment may only contain letters, digits and ' _.,:()/+-'.\n" if $comment !~ $nat_comment_re;
        my $sources = _nat_parse_sources($param->{sources} // '');

        my @rules;
        if (my $pid = $param->{preset}) {
            my $p = $NAT_PRESETS->{$pid};
            @rules = map { { proto => $_->[0], dport => $_->[1], to_port => $_->[2] } } @{ $p->{rules} };
            $comment = $p->{name} if $comment eq '';
            $comment =~ s/[^A-Za-z0-9 _.,:()\/+\-]//g;
        } else {
            die "Public port is required.\n" if !defined($param->{dport});
            my $dport = _nat_parse_ports($param->{dport}, 'public port');
            die "A target port cannot be combined with a port range.\n" if $dport =~ /-/ && $param->{to_port};
            @rules = ({ proto => $param->{proto} // 'tcp', dport => $dport, to_port => $param->{to_port} // '' });
        }

        # The uplink (interface with the default route) carries the management access:
        # forwarding one of its ports to a guest would cut the GUI/SSH of this host.
        my $uplink = grep { $_->{default_route} && $_->{name} eq $param->{iface} } @{ _host_ipv4_ifaces() };
        my @critical;
        if ($uplink) {
            foreach my $r (@rules) {
                next if $r->{proto} eq 'udp';
                my ($lo, $hi) = split('-', $r->{dport});
                $hi //= $lo;
                foreach my $c (@$NAT_CRITICAL_PORTS) {
                    push @critical, "$c->[2] ($c->[0]" . ($c->[1] != $c->[0] ? "-$c->[1]" : '') . "/tcp)"
                        if $lo <= $c->[1] && $hi >= $c->[0];
                }
            }
        }

        my $external = _nat_external_overlaps($param->{iface}, \@rules);

        my $add = sub {
            my $cfg = shift;
            my @ids;
            foreach my $r (@rules) {
                my $clash = grep {
                    $_->{iface} eq $param->{iface} && $_->{dport} eq $r->{dport}
                        && ($_->{proto} eq $r->{proto} || $_->{proto} eq 'both' || $r->{proto} eq 'both')
                } @{ $cfg->{forwards} };
                die "Port $r->{dport}/$r->{proto} on $param->{iface} is already forwarded.\n" if $clash;
                push @{ $cfg->{forwards} }, {
                    id => _nat_next_id($cfg->{forwards}), iface => $param->{iface}, proto => $r->{proto},
                    dport => $r->{dport}, to_ip => $param->{to_ip}, to_port => $r->{to_port} ? int($r->{to_port}) : '',
                    comment => $comment, enabled => 1, (@$sources ? (sources => $sources) : ()),
                };
                push @ids, $cfg->{forwards}->[-1]->{id};
            }
            return \@ids;
        };

        if ($param->{preview}) {
            my $cfg = _nat_get_config($param->{node});
            my %new = map { $_ => 1 } @{ $add->($cfg) };
            my $pub = {};
            if ($cfg->{options}->{hairpin}) {
                foreach my $i (@{ _host_ipv4_ifaces() }) {
                    $pub->{ $i->{name} } = [map { (split('/', $_))[0] } @{ $i->{ips} }];
                }
            }
            my @lines = grep { /comment "(?:fwd|hairpin) (\d+)\b/ && $new{$1} } split(/\n/, _nat_ruleset($cfg, $pub));
            s/^\s+// foreach @lines;
            return {
                success => 1, preview => 1, rules => \@lines, uplink => $uplink ? 1 : 0, critical => \@critical,
                external => $external,
                message => @critical
                    ? 'Management ports of the host on the uplink: ' . join(', ', @critical) . '.'
                    : scalar(keys %new) . ' port forward(s) would be added.',
            };
        }
        die "Refusing to forward management ports of this host on the uplink $param->{iface}: "
            . join(', ', @critical) . ". You would lose access to the host. Use 'force' to do it anyway.\n"
            if @critical && !$param->{force};
        die "The port is also forwarded by a rule outside the plugin: " . join('; ', @$external)
            . ". Only one of the rules takes effect and which one is not predictable. Remove the other rule first"
            . " or use 'ignore_external'.\n"
            if @$external && !$param->{ignore_external};

        my $rb = $param->{rollback}
            ? _safe_begin('nat', $param->{node}, "port forward on $param->{iface}", $param->{rollback})
            : undef;
        my $added = eval { _nat_update($param->{node}, sub { return scalar(@{ $add->(shift) }); }) };
        if (my $err = $@) {
            if ($rb) {
                my $note = _safe_abort($rb->{id});
                if ($note ne '' && !ref($err)) {
                    $err =~ s/\s+$//;
                    $err .= "$note\n";
                }
            }
            die $err;
        }
        return { success => 1, message => "$added port forward(s) added and applied.", rollback => $rb };
    },
});

# ============================================================
# PUT /api2/json/nodes/{node}/homelab-tools/nat-forward
# Change the allowed source addresses of an existing forward.
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_forward_update',
    path      => 'nat-forward',
    method    => 'PUT',
    proxyto   => 'node',
    protected => 1,
    description => 'Change the allowed source addresses of a port forward and apply the rules.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => { type => 'integer', minimum => 1 },
            sources => { type => 'string', maxLength => 1024, optional => 1, default => '',
                description => 'Allowed source IPv4 addresses/networks (max. 32). Empty: from everywhere.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $sources = _nat_parse_sources($param->{sources} // '');
        _nat_update($param->{node}, sub {
            my $cfg = shift;
            my ($f) = grep { $_->{id} == $param->{id} } @{ $cfg->{forwards} };
            die "Port forward $param->{id} not found.\n" if !$f;
            if (@$sources) { $f->{sources} = $sources; } else { delete $f->{sources}; }
        });
        return {
            success => 1,
            message => @$sources ? "Port forward $param->{id}: only from " . join(', ', @$sources) . '.'
                : "Port forward $param->{id}: from everywhere.",
        };
    },
});

# ============================================================
# DELETE /api2/json/nodes/{node}/homelab-tools/nat-forward
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_forward_delete',
    path      => 'nat-forward',
    method    => 'DELETE',
    proxyto   => 'node',
    protected => 1,
    description => 'Delete a port forward and apply the rules.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => { type => 'integer', minimum => 1 },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        _nat_update($param->{node}, sub {
            my $cfg = shift;
            my $before = @{ $cfg->{forwards} };
            $cfg->{forwards} = [grep { $_->{id} != $param->{id} } @{ $cfg->{forwards} }];
            die "Port forward $param->{id} not found.\n" if @{ $cfg->{forwards} } == $before;
        });
        return { success => 1, message => "Port forward removed." };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/nat-onetoone
# 1:1 NAT: an additional public IPv4 of the host goes completely (all ports) to one guest, and the
# guest's outgoing traffic leaves with that address. The guest keeps its private address.
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_onetoone_add',
    path      => 'nat-onetoone',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Map an additional public IPv4 1:1 (all ports, both directions) to a guest IP and apply the rules.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            iface => { type => 'string', maxLength => 15, description => 'Interface the additional address arrives on (e.g. vmbr0).' },
            public_ip => { type => 'string', maxLength => 15, description => 'Additional public IPv4 address.' },
            to_ip => { type => 'string', maxLength => 15, description => 'Private IPv4 of the guest.' },
            comment => { type => 'string', optional => 1, maxLength => 64 },
            preview => { type => 'boolean', optional => 1, default => 0,
                description => 'Only return the nftables rules that would be added, change nothing.' },
            force => { type => 'boolean', optional => 1, default => 0,
                description => 'Allow an address that is also configured on the host (all its ports go to the guest).' },
            ignore_external => { type => 'boolean', optional => 1, default => 0,
                description => 'Add the entry although DNAT rules outside the plugin exist on the interface or the address is already routed outside the plugin.' },
            rollback => { type => 'integer', minimum => 0, maximum => 600, optional => 1, default => 0,
                description => 'Revert automatically after this many seconds unless confirmed with safe-confirm. 0 = no rollback.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        die "Invalid interface '$param->{iface}'.\n" if $param->{iface} !~ $nat_iface_re;
        _nat_check_ipv4($param->{public_ip}, 0);
        _nat_check_ipv4($param->{to_ip}, 0);
        die "Public and guest address must differ.\n" if $param->{public_ip} eq $param->{to_ip};
        my $comment = $param->{comment} // '';
        die "Comment may only contain letters, digits and ' _.,:()/+-'.\n" if $comment !~ $nat_comment_re;

        # An address of the host itself would send all its ports (SSH, GUI) to the guest. The main
        # address of the default-route interface is refused, other host addresses need 'force'.
        my $ifs = _host_ipv4_ifaces();
        my ($uplink) = grep { $_->{default_route} } @$ifs;
        my $is_uplink = $uplink && $uplink->{name} eq $param->{iface} ? 1 : 0;
        my $main = $uplink && @{ $uplink->{ips} } ? (split('/', $uplink->{ips}->[0]))[0] : '';
        die "$param->{public_ip} is the main address of this host ($uplink->{name}): all its ports, also SSH and"
            . " the GUI, would go to the guest.\n" if $main ne '' && $param->{public_ip} eq $main;
        my @local = map { $_->{name} } grep { my $i = $_; grep { (split('/', $_))[0] eq $param->{public_ip} } @{ $i->{ips} } } @$ifs;

        my $external = _nat_external_overlaps($param->{iface}, [{ proto => 'both', dport => '1-65535' }]);
        # Routes set outside the plugin (e.g. the address already routed to a guest by hand): the DNAT
        # would catch the traffic before routing. Very broad routes (shorter than /8, e.g. the
        # 0.0.0.0/1 + 128.0.0.0/1 of a VPN) are not taken as a conflict.
        my @routes = map { _nat_route_text($_) }
            grep { my ($len) = $_->{dst} =~ m!/(\d+)$!; $len >= 8 && _ipv4_overlap($_->{dst}, $param->{public_ip}) }
            @{ _nat_external_routes()->{routes} };

        my $add = sub {
            my $cfg = shift;
            foreach my $r (@{ $cfg->{routes} }) {
                die "$param->{public_ip} is part of the routed network $r->{cidr}.\n" if _ipv4_overlap($r->{cidr}, $param->{public_ip});
            }
            foreach my $o (@{ $cfg->{onetoone} }) {
                die "$param->{public_ip} is already mapped (to $o->{to_ip}).\n" if $o->{public_ip} eq $param->{public_ip};
                die "$param->{to_ip} already has the additional address $o->{public_ip}.\n" if $o->{to_ip} eq $param->{to_ip};
            }
            my $id = _nat_next_id($cfg->{onetoone});
            push @{ $cfg->{onetoone} }, {
                id => $id, iface => $param->{iface}, public_ip => $param->{public_ip}, to_ip => $param->{to_ip},
                comment => $comment, enabled => 1,
            };
            return $id;
        };

        if ($param->{preview}) {
            my $cfg = _nat_get_config($param->{node});
            my $id = $add->($cfg);
            my $pub = {};
            if ($cfg->{options}->{hairpin}) {
                foreach my $i (@$ifs) { $pub->{ $i->{name} } = [map { (split('/', $_))[0] } @{ $i->{ips} }]; }
            }
            my @lines = grep { /comment "1to1(?:-snat|-hairpin)? (\d+)\b/ && $1 == $id } split(/\n/, _nat_ruleset($cfg, $pub));
            s/^\s+// foreach @lines;
            my @fwd = grep { $_->{iface} eq $param->{iface} } @{ $cfg->{forwards} };
            return {
                success => 1, preview => 1, rules => \@lines, uplink => $is_uplink, external => $external,
                external_routes => \@routes,
                local => \@local, masquerade => scalar(@{ $cfg->{masquerade} }) ? 1 : 0,
                hairpin => $cfg->{options}->{hairpin} ? 1 : 0, forwards_on_iface => scalar(@fwd),
                message => "1:1 NAT $param->{public_ip} <-> $param->{to_ip} would be added.",
            };
        }
        die "$param->{public_ip} is also configured on the host (" . join(', ', @local) . "): all its ports would go to"
            . " the guest. Use 'force' to do it anyway.\n" if @local && !$param->{force};
        die "DNAT rules outside the plugin exist on $param->{iface}: " . join('; ', @$external)
            . ". They may catch traffic to the additional address. Use 'ignore_external' to add it anyway.\n"
            if @$external && !$param->{ignore_external};
        die "$param->{public_ip} is already routed outside the plugin: " . join('; ', @routes)
            . ". The 1:1 NAT would take the traffic away from that route. Remove the route first (e.g. the up line"
            . " in /etc/network/interfaces) or use 'ignore_external' to add it anyway.\n"
            if @routes && !$param->{ignore_external};

        my $rb = $param->{rollback}
            ? _safe_begin('nat', $param->{node}, "1:1 NAT $param->{public_ip} on $param->{iface}", $param->{rollback})
            : undef;
        eval { _nat_update($param->{node}, sub { $add->(shift) }) };
        if (my $err = $@) {
            if ($rb) {
                my $note = _safe_abort($rb->{id});
                if ($note ne '' && !ref($err)) {
                    $err =~ s/\s+$//;
                    $err .= "$note\n";
                }
            }
            die $err;
        }
        return {
            success => 1, rollback => $rb,
            message => "1:1 NAT $param->{public_ip} <-> $param->{to_ip} added and applied.",
        };
    },
});

# ============================================================
# DELETE /api2/json/nodes/{node}/homelab-tools/nat-onetoone
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_onetoone_delete',
    path      => 'nat-onetoone',
    method    => 'DELETE',
    proxyto   => 'node',
    protected => 1,
    description => 'Delete a 1:1 NAT entry and apply the rules.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => { type => 'integer', minimum => 1 },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        _nat_update($param->{node}, sub {
            my $cfg = shift;
            my $before = @{ $cfg->{onetoone} };
            $cfg->{onetoone} = [grep { $_->{id} != $param->{id} } @{ $cfg->{onetoone} }];
            die "1:1 NAT entry $param->{id} not found.\n" if @{ $cfg->{onetoone} } == $before;
        });
        return { success => 1, message => '1:1 NAT entry removed.' };
    },
});

# Routed entries with the gateway the guests use (first IPv4 of the bridge) and whether the
# route is set right now.
sub _nat_routes_status {
    my ($cfg) = @_;
    my %gw = map { $_->{name} => (split('/', $_->{ips}->[0]))[0] } @{ _host_ipv4_ifaces() };
    my $json = '';
    eval { run_command(['ip', '-j', '-4', 'route', 'show', 'proto', $NAT_ROUTE_PROTO], outfunc => sub { $json .= $_[0]; }, timeout => 10); };
    my $cur = eval { decode_json($json) } // [];
    my %set;
    foreach my $r (ref($cur) eq 'ARRAY' ? @$cur : ()) {
        my $dst = $r->{dst} // '';
        $dst .= '/32' if $dst !~ m!/!;
        $set{"$dst\@" . ($r->{dev} // '')} = 1;
    }
    return [map { { %$_, gateway => $gw{ $_->{dev} } // '', active => $set{"$_->{cidr}\@$_->{dev}"} ? 1 : 0 } }
        @{ $cfg->{routes} }];
}

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/nat-route
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_route_add',
    path      => 'nat-route',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Route an additional public IPv4 address or network (/24-/32) to a bridge, so guests there use it'
        . ' directly (no NAT).',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            cidr => { type => 'string', maxLength => 18,
                description => 'Additional public IPv4 address (a.b.c.d) or network (a.b.c.d/24 to /32).' },
            dev => { type => 'string', maxLength => 15, description => 'Bridge of the guests (e.g. vmbr1), not the uplink.' },
            comment => { type => 'string', optional => 1, maxLength => 64 },
            preview => { type => 'boolean', optional => 1, default => 0,
                description => 'Only return what would be done, change nothing.' },
            rollback => { type => 'integer', minimum => 0, maximum => 600, optional => 1, default => 0,
                description => 'Revert automatically after this many seconds unless confirmed with safe-confirm. 0 = no rollback.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $dev = $param->{dev};
        die "Invalid interface '$dev'.\n" if $dev !~ $nat_iface_re;
        my $cidr = $param->{cidr} =~ m!/! ? $param->{cidr} : "$param->{cidr}/32";
        _nat_check_ipv4($cidr, 1);
        my ($ip, $len) = split('/', $cidr, 2);
        die "Only networks from /24 (256 addresses) to /32 can be routed.\n" if $len < 24;
        my $range = _ipv4_range($cidr) or die "Invalid address '$cidr'.\n";
        my $net = join('.', unpack('C4', pack('N', $range->[0]))) . "/$len";
        die "$cidr is not a network address; did you mean $net?\n" if $net ne "$ip/$len";
        foreach my $bad ('0.0.0.0/8', '10.0.0.0/8', '100.64.0.0/10', '127.0.0.0/8', '169.254.0.0/16',
                         '172.16.0.0/12', '192.168.0.0/16', '224.0.0.0/3') {
            die "$net is not a public address (overlaps $bad). Private guests belong in the private network itself.\n"
                if _ipv4_overlap($net, $bad);
        }

        my $ifs = _host_ipv4_ifaces();
        my ($br) = grep { $_->{name} eq $dev } @$ifs;
        die "$dev is not a bridge of this host.\n" if !-d "/sys/class/net/$dev/bridge";
        die "$dev has no IPv4 address: guests need one as their gateway (e.g. the private network of the"
            . " Network Wizard).\n" if !$br;
        die "$dev is the uplink (default route): addresses there are not routed but bridged.\n" if $br->{default_route};
        my $gw = (split('/', $br->{ips}->[0]))[0];

        # existing routes of the host (also the networks of its interfaces), except our own
        my $json = '';
        eval { run_command(['ip', '-j', '-4', 'route', 'show', 'table', 'all'], outfunc => sub { $json .= $_[0]; }, timeout => 10); };
        my $cur = eval { decode_json($json) } // [];
        foreach my $r (ref($cur) eq 'ARRAY' ? @$cur : ()) {
            my $dst = $r->{dst} // '';
            next if $dst eq '' || $dst eq 'default' || ($r->{protocol} // '') eq "$NAT_ROUTE_PROTO";
            next if ($r->{type} // 'unicast') !~ /^(?:unicast|local)$/ || $dst !~ m!^\d{1,3}(?:\.\d{1,3}){3}(?:/\d{1,2})?$!;
            die "$net overlaps the existing route $dst" . ($r->{dev} ? " (dev $r->{dev})" : '') . ".\n"
                if _ipv4_overlap($net, $dst);
        }
        my $client = _ip_normalize(eval { PVE::RPCEnvironment::get()->get_client_ip() }) // '';
        die "$net contains your own address $client: the host would send your connection to the bridge.\n"
            if $client =~ /^\d{1,3}(?:\.\d{1,3}){3}$/ && _ipv4_overlap($net, $client);

        my $comment = $param->{comment} // '';
        die "Comment may only contain letters, digits and ' _.,:()/+-'.\n" if $comment !~ $nat_comment_re;

        my $add = sub {
            my $cfg = shift;
            foreach my $r (@{ $cfg->{routes} }) {
                die "$net overlaps the routed network $r->{cidr} (via $r->{dev}).\n" if _ipv4_overlap($net, $r->{cidr});
            }
            foreach my $o (@{ $cfg->{onetoone} }) {
                die "$o->{public_ip} of $net is already used for 1:1 NAT.\n" if _ipv4_overlap($net, $o->{public_ip});
            }
            my $id = _nat_next_id($cfg->{routes});
            push @{ $cfg->{routes} }, { id => $id, cidr => $net, dev => $dev, comment => $comment, enabled => 1 };
            return $id;
        };

        my $first = join('.', unpack('C4', pack('N', $range->[0])));
        my $guest = $len == 32 ? "$first/32" : "$first/32 (any address of $net)";
        my $res = {
            cidr => $net, dev => $dev, gateway => $gw,
            commands => ["ip -4 route replace $net dev $dev proto $NAT_ROUTE_PROTO"],
            guest => "IPv4 $guest, gateway $gw",
        };
        if ($param->{preview}) {
            $add->(_nat_get_config($param->{node}));
            return { %$res, success => 1, preview => 1, message => "$net would be routed to $dev." };
        }
        my $rb = $param->{rollback}
            ? _safe_begin('nat', $param->{node}, "route $net to $dev", $param->{rollback})
            : undef;
        eval { _nat_update($param->{node}, sub { $add->(shift) }) };
        if (my $err = $@) {
            if ($rb) {
                my $note = _safe_abort($rb->{id});
                if ($note ne '' && !ref($err)) {
                    $err =~ s/\s+$//;
                    $err .= "$note\n";
                }
            }
            die $err;
        }
        return { %$res, success => 1, rollback => $rb, message => "$net is routed to $dev." };
    },
});

# ============================================================
# DELETE /api2/json/nodes/{node}/homelab-tools/nat-route
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_route_delete',
    path      => 'nat-route',
    method    => 'DELETE',
    proxyto   => 'node',
    protected => 1,
    description => 'Remove a routed address or network.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => { type => 'integer', minimum => 1 },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        _nat_update($param->{node}, sub {
            my $cfg = shift;
            my $before = @{ $cfg->{routes} };
            $cfg->{routes} = [grep { $_->{id} != $param->{id} } @{ $cfg->{routes} }];
            die "Routed entry $param->{id} not found.\n" if @{ $cfg->{routes} } == $before;
        });
        return { success => 1, message => 'Route removed.' };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/nat-masquerade
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_masquerade_add',
    path      => 'nat-masquerade',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Masquerade (outgoing NAT) a private guest network behind an outgoing interface.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            source => { type => 'string', maxLength => 18, description => 'Private network, e.g. 10.10.10.0/24.' },
            oif => { type => 'string', maxLength => 15, description => 'Outgoing interface (public side, e.g. vmbr0).' },
            comment => { type => 'string', optional => 1, maxLength => 64 },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        _nat_check_ipv4($param->{source}, 1);
        die "Invalid interface '$param->{oif}'.\n" if $param->{oif} !~ $nat_iface_re;
        my $comment = $param->{comment} // '';
        die "Comment may only contain letters, digits and ' _.,:()/+-'.\n" if $comment !~ $nat_comment_re;
        _nat_update($param->{node}, sub {
            my $cfg = shift;
            die "$param->{source} via $param->{oif} is already masqueraded.\n"
                if grep { $_->{source} eq $param->{source} && $_->{oif} eq $param->{oif} } @{ $cfg->{masquerade} };
            push @{ $cfg->{masquerade} }, {
                id => _nat_next_id($cfg->{masquerade}), source => $param->{source}, oif => $param->{oif}, comment => $comment,
            };
        });
        return { success => 1, message => "Masquerading for $param->{source} via $param->{oif} active." };
    },
});

# ============================================================
# DELETE /api2/json/nodes/{node}/homelab-tools/nat-masquerade
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_masquerade_delete',
    path      => 'nat-masquerade',
    method    => 'DELETE',
    proxyto   => 'node',
    protected => 1,
    description => 'Delete a masquerade rule and apply the rules.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => { type => 'integer', minimum => 1 },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        _nat_update($param->{node}, sub {
            my $cfg = shift;
            my $before = @{ $cfg->{masquerade} };
            $cfg->{masquerade} = [grep { $_->{id} != $param->{id} } @{ $cfg->{masquerade} }];
            die "Masquerade rule $param->{id} not found.\n" if @{ $cfg->{masquerade} } == $before;
        });
        return { success => 1, message => "Masquerade rule removed." };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/nat-options
# ============================================================
__PACKAGE__->register_method({
    name      => 'nat_options',
    path      => 'nat-options',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Hairpin NAT and IPv6 forwarding of this node.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            hairpin => { type => 'boolean', optional => 1,
                description => 'Guests reach port forwards via the public IP (needs a masquerade rule for their network).' },
            ipv6_forward => { type => 'boolean', optional => 1,
                description => 'Enable IPv6 forwarding (routed IPv6 for guests, no NAT).' },
            ipv6_uplink => { type => 'string', optional => 1, maxLength => 15,
                description => 'Uplink interface that gets accept_ra=2 (keeps SLAAC working). Empty: none.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        die "Invalid interface '$param->{ipv6_uplink}'.\n"
            if defined($param->{ipv6_uplink}) && $param->{ipv6_uplink} ne '' && $param->{ipv6_uplink} !~ $nat_iface_re;
        _nat_update($param->{node}, sub {
            my $cfg = shift;
            foreach my $k (qw(hairpin ipv6_forward)) {
                $cfg->{options}->{$k} = $param->{$k} ? 1 : 0 if defined($param->{$k});
            }
            $cfg->{options}->{ipv6_uplink} = $param->{ipv6_uplink} if defined($param->{ipv6_uplink});
        });
        return { success => 1, message => 'NAT options saved and applied.' };
    },
});

# ################################################################
# MODULE: Safe Apply (automatic rollback)
# ################################################################
#
# Changes that can cut the connection to the host (Network Wizard, firewall
# lockdown, port forwards on the uplink) are applied with a safety net:
#   1. the affected files are copied to /var/lib/pve-homelab-tools/rollback/<id>/
#      together with a generated revert.sh (constant paths only),
#   2. a transient systemd timer (systemd-run, outside pvedaemon/pveproxy) runs
#      revert.sh after the timeout,
#   3. the GUI shows a countdown; "Keep" (safe-confirm) stops the timer and
#      deletes the snapshot, "Revert now" (safe-revert) runs revert.sh at once.
# If the browser loses the connection, nobody confirms and the host reverts by itself.
# Only one pending rollback per node. Files in /etc/pve (cluster.fw, NAT config) are
# restored on the node that holds the snapshot; pmxcfs distributes them.
# Transient timers do not survive a reboot: a snapshot whose timer is gone is
# listed as pending without timer and must be kept or reverted by hand.

my $SAFE_DIR = "$HB_STATE_DIR/rollback";
my $SAFE_LOCK = "$HB_STATE_DIR/rollback.lck";
my $SAFE_UNIT = 'pve-homelab-rollback';
my $SAFE_DEFAULT_TIMEOUT = 60;
my $safe_id_re = qr/^(\d{10}-[0-9a-f]{8})$/;
my $safe_unit_re = qr/^(pve-homelab-rollback-\d{10}-[0-9a-f]{8}-\d{10})$/;

sub _safe_untaint_node {
    my ($node) = @_;
    my ($n) = ($node // '') =~ /^([A-Za-z0-9][A-Za-z0-9.\-]{0,62})$/ or die "Invalid node name.\n";
    return $n;
}

sub _safe_untaint_id {
    my ($id) = @_;
    my ($i) = ($id // '') =~ $safe_id_re or die "Invalid rollback id.\n";
    return $i;
}

sub _safe_dir { return "$SAFE_DIR/$_[0]"; }

# serializes begin/arm/confirm on this node
sub _safe_lock {
    my ($code) = @_;
    mkdir($HB_STATE_DIR, 0755) if !-d $HB_STATE_DIR;
    my $res = PVE::Tools::lock_file($SAFE_LOCK, 10, $code);
    die $@ if $@;
    return $res;
}

# files saved per kind; the NAT unit file is handled separately
sub _safe_files {
    my ($kind, $node) = @_;
    my @nat = (_nat_config_file($node), $NAT_NFT_FILE, $NAT_SYSCTL, $NAT_SYSCTL6, $NAT_ROUTES_SH);
    return [$FW_CLUSTER_FILE, $FW_STATE_FILE] if $kind eq 'firewall';
    return \@nat if $kind eq 'nat';
    return ['/etc/network/interfaces', @nat] if $kind eq 'network';
    die "Unknown rollback kind '$kind'.\n";
}

sub _safe_read_meta {
    my ($id) = @_;
    my $f = _safe_dir($id) . '/meta.json';
    return undef if !-f $f;
    my $m = eval { decode_json(file_get_contents($f)) };
    return ref($m) eq 'HASH' ? $m : undef;
}

sub _safe_write_meta {
    my ($id, $meta) = @_;
    PVE::Tools::file_set_contents(_safe_dir($id) . '/meta.json', JSON->new->canonical->encode($meta), 0600);
}

sub _safe_timer_active {
    my ($unit) = @_;
    return 0 if !defined($unit) || $unit !~ $safe_unit_re;
    my $u = $1;
    my $ok = eval {
        run_command(['systemctl', 'is-active', '--quiet', "$u.timer"], outfunc => sub {}, errfunc => sub {}, timeout => 10);
        1;
    };
    return $ok ? 1 : 0;
}

sub _safe_stop_timer {
    my ($unit) = @_;
    return if !defined($unit) || $unit !~ $safe_unit_re;
    my $u = $1;
    eval { run_command(['systemctl', 'stop', "$u.timer"], outfunc => sub {}, errfunc => sub {}, timeout => 30); };
    warn "homelab-tools: could not stop $u.timer: $@" if $@;
}

# Remove a snapshot directory (two levels, names untainted one by one)
sub _safe_remove_dir {
    my ($id) = @_;
    my $d = _safe_dir(_safe_untaint_id($id));
    return if !-d $d;
    foreach my $sub ("$d/files", $d) {
        next if !-d $sub;
        opendir(my $dh, $sub) or next;
        my @names = grep { $_ ne '.' && $_ ne '..' } readdir($dh);
        closedir($dh);
        foreach my $n (@names) {
            my ($clean) = $n =~ /^([A-Za-z0-9._\-]+)$/ or next;
            next if -d "$sub/$clean";
            unlink("$sub/$clean");
        }
    }
    rmdir("$d/files");
    rmdir($d) or warn "homelab-tools: could not remove $d: $!\n";
}

# all snapshots of this node: [{ meta, state, ... }]; drops finished ones after an hour
sub _safe_list {
    my $res = [];
    return $res if !-d $SAFE_DIR;
    opendir(my $dh, $SAFE_DIR) or return $res;
    my @ids = map { /$safe_id_re/ ? $1 : () } readdir($dh);
    closedir($dh);
    my $now = time();
    foreach my $id (sort @ids) {
        my $d = _safe_dir($id);
        my $meta = _safe_read_meta($id);
        my $armed = -f "$d/armed";
        my $reverted = -f "$d/reverted" ? ((stat("$d/reverted"))[9] // $now) : 0;
        if (!$armed) {
            my $age = $now - ($reverted || (stat($d))[9] || $now);
            if ($age > 3600) { _safe_remove_dir($id); next; }
        }
        next if !$meta;
        my $failed = !$armed && -f "$d/failed";
        my $state = $armed ? 'pending' : ($failed ? 'failed' : ($reverted ? 'reverted' : 'unknown'));
        my $errors;
        if ($failed) {
            $errors = eval { PVE::Tools::file_get_contents("$d/errors", 4096) } // '';
            $errors =~ s/\s+$//;
        }
        my $timer = $armed ? _safe_timer_active($meta->{unit}) : 0;
        push @$res, {
            id          => $id,
            kind        => $meta->{kind},
            node        => $meta->{node},
            description => $meta->{description} // '',
            user        => $meta->{user} // '',
            created     => $meta->{created},
            expires     => $meta->{expires},
            timeout     => $meta->{timeout},
            remaining   => $armed ? ($meta->{expires} - $now > 0 ? $meta->{expires} - $now : 0) : 0,
            state       => $state,
            timer_active => $timer,
            reverted_at => $reverted || undef,
            ($failed ? (errors => $errors) : ()),
        };
    }
    return $res;
}

sub _safe_timeout {
    my ($t) = @_;
    $t //= $SAFE_DEFAULT_TIMEOUT;
    my ($v) = "$t" =~ /^(\d{1,4})$/ or die "Invalid rollback timeout.\n";
    die "Rollback timeout must be between 30 and 600 seconds.\n" if $v < 30 || $v > 600;
    return int($v);
}

# (Re)start the rollback timer of a snapshot: new transient unit per arm
sub _safe_arm {
    my ($id, $timeout) = @_;
    $id = _safe_untaint_id($id);
    $timeout = _safe_timeout($timeout);
    my $d = _safe_dir($id);
    my $meta = _safe_read_meta($id) or die "Rollback $id not found.\n";
    die "Rollback $id is no longer pending.\n" if !-f "$d/armed";
    my $expires = time() + $timeout;
    my $unit = "$SAFE_UNIT-$id-$expires";
    my $old = $meta->{unit};
    # start the new timer first: if that fails, the old one still protects the change
    if (!defined($old) || $old ne $unit) {
        run_command(['systemd-run', "--unit=$unit", '--quiet', "--description=Hotte Lab Tools: automatic rollback $id",
            "--on-active=${timeout}s", '--timer-property=AccuracySec=1s', '--timer-property=RemainAfterElapse=no',
            '/bin/sh', "$d/revert.sh"],
            outfunc => sub {}, timeout => 30);
        _safe_stop_timer($old) if $old;
    }
    $meta->{unit} = $unit;
    $meta->{expires} = $expires;
    $meta->{timeout} = $timeout;
    _safe_write_meta($id, $meta);
    return { id => $id, node => $meta->{node}, expires => $expires, timeout => $timeout, remaining => $timeout };
}

sub _safe_sh_quote {
    my ($s) = @_;
    die "unsafe path '$s'\n" if $s !~ m{^[A-Za-z0-9._/\-]+$};
    return "'$s'";
}

# Generated revert script: only constant paths, the id and the node name (both untainted)
sub _safe_revert_script {
    my ($id, $kind, $entries, $ctx) = @_;
    my $q = \&_safe_sh_quote;
    my $d = $q->(_safe_dir($id));
    my @s = (
        '#!/bin/sh',
        "# Hotte Lab Tools for Proxmox VE - automatic rollback $id ($kind), generated",
        "D=$d",
        '[ -d "$D/files" ] || exit 0',
        'exec 9>>"$D/lock"',
        'flock 9',
        '[ -f "$D/armed" ] || exit 0',
        'rm -f "$D/armed"',
        "echo \"rollback $id ($kind): restoring files\"",
        'RC=0',
        'fail() { echo "rollback: $*" >&2; echo "$*" >> "$D/errors"; RC=1; }',
        'put() { if cat "$D/files/$1" > "$2.homelab-rollback" && mv -f "$2.homelab-rollback" "$2"; then :; '
            . 'else rm -f "$2.homelab-rollback"; fail "could not restore $2"; fi; }',
    );
    foreach my $e (@$entries) {
        push @s, $e->{saved} ? "put $e->{index} " . $q->($e->{path}) : 'rm -f ' . $q->($e->{path});
    }
    if ($kind eq 'network') {
        push @s, 'rm -f /etc/network/interfaces.new',
            'ifreload -a || fail "ifreload -a failed"';
    }
    if ($kind eq 'network' || $kind eq 'nat') {
        my $unit = "/etc/systemd/system/$NAT_UNIT.service";
        if (!$ctx->{nat_unit_existed}) {
            push @s, "if [ -f '$unit' ]; then systemctl disable --now '$NAT_UNIT.service' >/dev/null 2>&1; "
                . "rm -f '$unit'; systemctl daemon-reload; fi";
        }
        push @s, "if [ -f '$NAT_NFT_FILE' ]; then $NFT -f '$NAT_NFT_FILE' || fail \"nft -f $NAT_NFT_FILE failed\"; "
            . "else $NFT delete table ip $NAT_TABLE >/dev/null 2>&1; fi";
        push @s, "if [ -f '$NAT_ROUTES_SH' ]; then /bin/sh '$NAT_ROUTES_SH' || fail \"$NAT_ROUTES_SH failed\"; "
            . "else ip -4 route flush proto $NAT_ROUTE_PROTO >/dev/null 2>&1; fi";
        push @s, "sysctl -q -w net.ipv4.ip_forward=$ctx->{ip_forward}" if defined($ctx->{ip_forward});
        push @s, "sysctl -q -w net.ipv6.conf.all.forwarding=$ctx->{ip6_forward}" if defined($ctx->{ip6_forward});
    }
    # firewall: pve-firewall reads the restored cluster.fw within 10 seconds
    # 'reverted' marks the run as finished; 'failed' says that a step of it did not work
    push @s, 'date +%s > "$D/reverted"',
        'if [ "$RC" -ne 0 ]; then date +%s > "$D/failed"; '
            . "logger -p user.err -t pve-homelab-tools \"rollback $id ($kind) FAILED, see \$D/errors\" || true; "
            . "echo \"rollback $id ($kind): FAILED\"; exit 1; fi",
        "logger -t pve-homelab-tools \"rollback $id ($kind) applied\" || true",
        "echo \"rollback $id ($kind): done\"", '';
    return join("\n", @s);
}

# Snapshot the files of a kind and arm the rollback timer. Returns { id, node, expires, timeout, remaining }.
sub _safe_begin {
    my ($kind, $node, $description, $timeout) = @_;
    $node = _safe_untaint_node($node);
    $timeout = _safe_timeout($timeout);
    my $rpcenv = PVE::RPCEnvironment::get();
    my $user = eval { $rpcenv->get_user() } // '';
    return _safe_lock(sub {
        if (my ($p) = grep { $_->{state} eq 'pending' } @{ _safe_list() }) {
            die "Another change ($p->{description}) is still waiting for confirmation (rollback $p->{id}). "
                . "Keep or revert it first.\n";
        }
        # not rand(): pvedaemon workers are forked from one parent and inherit its seed
        my $rnd = '';
        if (open(my $fh, '<', '/dev/urandom')) { read($fh, $rnd, 4); close($fh); }
        $rnd = pack('N', ($$ ^ time()) & 0xffffffff) if length($rnd) != 4;
        my $id = sprintf('%010d-%s', time(), unpack('H8', $rnd));
        ($id) = $id =~ $safe_id_re;
        my $d = _safe_dir($id);
        mkdir($SAFE_DIR, 0700) if !-d $SAFE_DIR;
        mkdir($d, 0700) or die "mkdir $d: $!\n";
        mkdir("$d/files", 0700) or die "mkdir $d/files: $!\n";
        my @entries;
        my $i = 0;
        eval {
            foreach my $path (@{ _safe_files($kind, $node) }) {
                my $e = { path => $path, index => $i++, saved => 0 };
                if (-f $path) {
                    PVE::Tools::file_set_contents("$d/files/$e->{index}", file_get_contents($path, 16 * 1024 * 1024), 0600);
                    $e->{saved} = 1;
                }
                push @entries, $e;
            }
            my $ctx = { nat_unit_existed => -f "/etc/systemd/system/$NAT_UNIT.service" ? 1 : 0 };
            foreach my $s (['ip_forward', '/proc/sys/net/ipv4/ip_forward'],
                           ['ip6_forward', '/proc/sys/net/ipv6/conf/all/forwarding']) {
                my ($v) = (PVE::Tools::file_read_firstline($s->[1]) // '') =~ /^([01])$/;
                $ctx->{ $s->[0] } = $v;
            }
            PVE::Tools::file_set_contents("$d/revert.sh", _safe_revert_script($id, $kind, \@entries, $ctx), 0700);
            _safe_write_meta($id, {
                id => $id, kind => $kind, node => $node, description => $description // '', user => $user,
                created => time(), files => [map { { path => $_->{path}, saved => $_->{saved} } } @entries],
            });
            PVE::Tools::file_set_contents("$d/armed", time() . "\n", 0600);
        };
        if (my $err = $@) {
            _safe_remove_dir($id);
            die "Could not create the rollback snapshot: $err";
        }
        my $r = eval { _safe_arm($id, $timeout) };
        if (my $err = $@) {
            _safe_remove_dir($id);
            die "Could not start the rollback timer: $err";
        }
        return $r;
    });
}

# Apply failed right after _safe_begin: nothing to keep, drop the snapshot
sub _safe_discard {
    my ($id) = @_;
    eval {
        $id = _safe_untaint_id($id);
        my $meta = _safe_read_meta($id);
        unlink(_safe_dir($id) . '/armed');
        _safe_stop_timer($meta->{unit}) if $meta;
        _safe_remove_dir($id);
    };
    warn "homelab-tools: discarding rollback failed: $@" if $@;
}

# Apply failed after _safe_begin. If no snapshotted file changed, nothing went live: drop the
# snapshot. Otherwise a part may already be active (nft rules, routes): revert now instead of
# dropping the only safety net. Returns a note for the error message.
sub _safe_abort {
    my ($id) = @_;
    $id = eval { _safe_untaint_id($id) } // return '';
    my $d = _safe_dir($id);
    my $changed = eval {
        my $meta = _safe_read_meta($id) or return 0;
        my ($i, $c) = (0, 0);
        foreach my $f (@{ $meta->{files} // [] }) {
            my $idx = $i++;
            my $now = -f $f->{path} ? file_get_contents($f->{path}, 16 * 1024 * 1024) : undef;
            my $old = $f->{saved} ? file_get_contents("$d/files/$idx", 16 * 1024 * 1024) : undef;
            $c = 1 if defined($now) != defined($old) || (defined($now) && $now ne $old);
        }
        return $c;
    };
    $changed = 1 if $@; # unknown: better revert
    if (!$changed) {
        _safe_discard($id);
        return '';
    }
    my $meta = _safe_read_meta($id);
    _safe_stop_timer($meta->{unit}) if $meta;
    eval {
        run_command(['systemd-run', "--unit=$SAFE_UNIT-$id-abort-" . time(), '--quiet', '--wait', '--collect',
            "--description=Hotte Lab Tools: rollback $id after a failed change", '/bin/sh', "$d/revert.sh"],
            outfunc => sub {}, errfunc => sub {}, timeout => 180);
    };
    return -f "$d/reverted" && !-f "$d/failed"
        ? " (The part that was already applied has been reverted.)"
        : " (Reverting the part that was already applied did not work completely - check the host.)";
}

# firewall rollbacks touch cluster.fw -> need Sys.Modify on /
sub _safe_check_kind_perm {
    my ($meta) = @_;
    return if ($meta->{kind} // '') ne 'firewall';
    my $rpcenv = PVE::RPCEnvironment::get();
    $rpcenv->check($rpcenv->get_user(), '/', ['Sys.Modify']);
}

# --- IP helpers (client IP check of the firewall lockdown) ---

sub _ip_normalize {
    my ($ip) = @_;
    return undef if !defined($ip);
    $ip =~ s/^\[(.*)\]$/$1/;
    $ip =~ s/^::ffff:(\d+\.\d+\.\d+\.\d+)$/$1/i;
    return $ip;
}

# 1 if $ip lies inside $cidr (IPv4 or IPv6; a plain address counts as /32 or /128)
sub _ip_in_cidr {
    my ($ip, $cidr) = @_;
    my ($net, $len) = split('/', $cidr // '', 2);
    return 0 if !defined($ip) || !defined($net);
    my $fam = $ip =~ /:/ ? AF_INET6 : AF_INET;
    return 0 if ($net =~ /:/ ? AF_INET6 : AF_INET) != $fam;
    my $bits = $fam == AF_INET ? 32 : 128;
    $len //= $bits;
    return 0 if $len !~ /^\d+$/ || $len > $bits;
    my $pa = inet_pton($fam, $ip);
    my $pb = inet_pton($fam, $net);
    return 0 if !defined($pa) || !defined($pb);
    return substr(unpack('B*', $pa), 0, $len) eq substr(unpack('B*', $pb), 0, $len) ? 1 : 0;
}

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/safe-pending
# ============================================================
__PACKAGE__->register_method({
    name      => 'safe_pending',
    path      => 'safe-pending',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1,
    description => 'Changes of this node that wait for confirmation (automatic rollback) and recently reverted ones.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => { type => 'array', items => { type => 'object' } },
    code => sub {
        return _safe_list();
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/safe-begin
# ============================================================
__PACKAGE__->register_method({
    name      => 'safe_begin',
    path      => 'safe-begin',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Snapshot the network (/etc/network/interfaces + NAT) or NAT configuration of this node and '
        . 'arm an automatic rollback. Used by the Network Wizard before it applies the network configuration.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            kind => { type => 'string', enum => ['network', 'nat'], description => 'What to snapshot.' },
            description => { type => 'string', optional => 1, maxLength => 128 },
            timeout => { type => 'integer', minimum => 30, maximum => 600, optional => 1, default => $SAFE_DEFAULT_TIMEOUT,
                description => 'Seconds until the automatic rollback.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $desc = $param->{description} // ($param->{kind} eq 'network' ? 'network configuration' : 'NAT configuration');
        $desc =~ s/[^A-Za-z0-9 _.,:()\/+\->]//g;
        return _safe_begin($param->{kind}, $param->{node}, $desc, $param->{timeout});
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/safe-arm
# ============================================================
__PACKAGE__->register_method({
    name      => 'safe_arm',
    path      => 'safe-arm',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Restart the countdown of a pending rollback (after all apply steps are done).',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => { type => 'string', pattern => '\d{10}-[0-9a-f]{8}' },
            timeout => { type => 'integer', minimum => 30, maximum => 600, optional => 1, default => $SAFE_DEFAULT_TIMEOUT },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $id = _safe_untaint_id($param->{id});
        my $meta = _safe_read_meta($id) or die "Rollback $id not found.\n";
        _safe_check_kind_perm($meta);
        return _safe_lock(sub { return _safe_arm($id, $param->{timeout}); });
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/safe-confirm
# ============================================================
__PACKAGE__->register_method({
    name      => 'safe_confirm',
    path      => 'safe-confirm',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Keep a change: stop the rollback timer and delete the snapshot.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => { type => 'string', pattern => '\d{10}-[0-9a-f]{8}' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $id = _safe_untaint_id($param->{id});
        my $d = _safe_dir($id);
        my $meta = _safe_read_meta($id) or die "Rollback $id not found (already confirmed or expired).\n";
        _safe_check_kind_perm($meta);
        _safe_lock(sub {
            # same lock as revert.sh: either the revert already ran, or it never will
            PVE::Tools::lock_file("$d/lock", 30, sub {
                die "Too late: the change was already reverted.\n" if -f "$d/reverted" || !-f "$d/armed";
                unlink("$d/armed") or die "unlink $d/armed: $!\n";
            });
            die $@ if $@;
            _safe_stop_timer($meta->{unit});
            _safe_remove_dir($id);
        });
        return { success => 1, message => "Change kept ($meta->{description})." };
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/safe-revert
# ============================================================
__PACKAGE__->register_method({
    name      => 'safe_revert',
    path      => 'safe-revert',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Revert a pending change now (restores the snapshot and reloads network / NAT / firewall).',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            id => { type => 'string', pattern => '\d{10}-[0-9a-f]{8}' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $id = _safe_untaint_id($param->{id});
        my $d = _safe_dir($id);
        my $meta = _safe_read_meta($id) or die "Rollback $id not found.\n";
        _safe_check_kind_perm($meta);
        die "The change was already reverted.\n" if -f "$d/reverted";
        die "Rollback $id is no longer pending.\n" if !-f "$d/armed";
        _safe_stop_timer($meta->{unit});
        # run outside pvedaemon (ifreload/nft must not die with this request)
        my $out = '';
        eval {
            # unique name: after a client timeout the previous unit may still be running
            run_command(['systemd-run', "--unit=$SAFE_UNIT-$id-now-" . time(), '--quiet', '--wait', '--collect',
                "--description=Hotte Lab Tools: rollback $id", '/bin/sh', "$d/revert.sh"],
                outfunc => sub { $out .= "$_[0]\n"; }, errfunc => sub { $out .= "$_[0]\n"; }, timeout => 180);
        };
        my $err = $@;
        if (-f "$d/failed") {
            my $e = eval { PVE::Tools::file_get_contents("$d/errors", 4096) } // '';
            $e =~ s/\s+$//;
            die "Rollback ran, but not every step worked: $e. Check the host on the console.\n";
        }
        die "Rollback failed: $err$out" if $err || !-f "$d/reverted";
        return { success => 1, message => "Change reverted ($meta->{description})." };
    },
});

# ################################################################
# MODULE: IP Overview
# ################################################################

sub _parse_kv_list {
    my ($str) = @_;
    my %h;
    foreach my $kv (split(/,/, $str // '')) {
        my ($k, $v) = split(/=/, $kv, 2);
        $h{$k} = $v if defined($k);
    }
    return \%h;
}

sub _guest_config_lines {
    my ($type, $vmid) = @_;
    my $file = $type eq 'qemu' ? "/etc/pve/qemu-server/$vmid.conf" : "/etc/pve/lxc/$vmid.conf";
    my $content = -f $file ? (eval { file_get_contents($file) } // '') : '';
    $content =~ s/\n\[.*//s; # ignore snapshot sections
    my %cfg;
    foreach my $line (split(/\n/, $content)) {
        $cfg{$1} = $2 if $line =~ /^([a-z0-9_\-]+):\s*(.*?)\s*$/;
    }
    return \%cfg;
}

sub _qemu_running {
    my ($vmid) = @_;
    my $pid = PVE::Tools::file_read_firstline("/var/run/qemu-server/$vmid.pid");
    return ($pid && $pid =~ /^(\d+)$/ && -d "/proc/$1") ? 1 : 0;
}

# Strip the prefix length from "a.b.c.d/24"
sub _ip_noprefix {
    my ($ip) = @_;
    $ip //= '';
    $ip =~ s{/.*$}{};
    return $ip;
}

sub _is_ipv4 {
    return ($_[0] // '') =~ /^\d{1,3}(?:\.\d{1,3}){3}(?:\/\d+)?$/ ? 1 : 0;
}

# Addresses that are never useful as a guest address
sub _ip_ignored {
    return ($_[0] // '') =~ /^(?:127\.|169\.254\.|::1(?:\/|$)|fe80:)/i ? 1 : 0;
}

# First line of an error, trimmed and length-limited (for the GUI)
sub _short_error {
    my ($err) = @_;
    $err = "$err";
    $err =~ s/^\s+//;
    ($err) = split(/\n/, $err, 2);
    $err //= '';
    $err =~ s/\s+$//;
    $err = substr($err, 0, 200) if length($err) > 200;
    return $err;
}

# Is the QEMU guest agent enabled in the VM config (agent: 1 / enabled=1)?
sub _qemu_agent_enabled {
    my ($cfg) = @_;
    my $v = $cfg->{agent} // '';
    my $agent = _parse_kv_list($v);
    return ($v =~ /^1\b/ || ($agent->{enabled} // '') eq '1') ? 1 : 0;
}

my $GUEST_OUT_MAX = 1024 * 1024; # bytes read from a guest agent / ip -j (guest-controlled data)

# (MAC (lowercase) => [ip/prefix, ...], error) from the QEMU guest agent
sub _qemu_agent_ips {
    my ($vmid, $timeout) = @_;
    my ($json, $errtxt) = ('', '');
    eval {
        run_command(['qm', 'guest', 'cmd', $vmid, 'network-get-interfaces'],
            outfunc => sub { $json .= $_[0] if length($json) < $GUEST_OUT_MAX; },
            errfunc => sub { $errtxt .= $_[0] . "\n" if length($errtxt) < 4096; },
            timeout => $timeout // 8);
    };
    if (my $err = $@) {
        my $msg = _short_error($errtxt ne '' ? $errtxt : $err);
        $msg = 'timeout waiting for the guest agent' if $err =~ /got timeout/i;
        return ({}, $msg);
    }
    my $list = eval { decode_json($json) };
    return ({}, 'unexpected guest agent answer') if ref($list) ne 'ARRAY';
    my %res;
    foreach my $if (@$list) {
        next if ref($if) ne 'HASH';
        my $mac = lc($if->{'hardware-address'} // '');
        next if !$mac || $mac eq '00:00:00:00:00:00';
        foreach my $a (@{ $if->{'ip-addresses'} // [] }) {
            my $ip = $a->{'ip-address'} // next;
            next if _ip_ignored($ip);
            push @{ $res{$mac} }, "$ip/" . ($a->{prefix} // '') if @{ $res{$mac} // [] } < 64;
        }
    }
    return (\%res, '');
}

# Running state of a CT via lxc-info
sub _lxc_info {
    my ($vmid) = @_;
    my $running = 0;
    eval {
        run_command(['lxc-info', '-n', $vmid, '-s', '-H'], outfunc => sub {
            $running = 1 if $_[0] =~ /^(?:State:\s*)?RUNNING\s*$/;
        }, errfunc => sub {}, noerr => 1, timeout => 5);
    };
    return $running;
}

# (MAC (lowercase) => [ip/prefix, ...], error) of a running CT. lxc-info does not map
# addresses to interfaces and `pct exec ... ip` fails in minimal CTs (busybox), so the
# network namespace of the CT init process is entered from the host side.
sub _lxc_live_ips {
    my ($vmid) = @_;
    my $pid;
    eval {
        run_command(['lxc-info', '-n', $vmid, '-p', '-H'], outfunc => sub {
            $pid = $1 if $_[0] =~ /^(?:PID:\s*)?(\d+)\s*$/;
        }, errfunc => sub {}, noerr => 1, timeout => 5);
    };
    return ({}, 'cannot determine the init PID of the CT') if !$pid;
    my ($json, $errtxt) = ('', '');
    eval {
        run_command(['nsenter', "--net=/proc/$pid/ns/net", 'ip', '-j', 'addr'],
            outfunc => sub { $json .= $_[0] if length($json) < $GUEST_OUT_MAX; },
            errfunc => sub { $errtxt .= $_[0] . "\n" if length($errtxt) < 4096; }, timeout => 8);
    };
    if (my $err = $@) {
        return ({}, _short_error($errtxt ne '' ? $errtxt : $err));
    }
    my $list = eval { decode_json($json) };
    return ({}, 'unexpected ip output') if ref($list) ne 'ARRAY';
    my %res;
    foreach my $if (@$list) {
        next if ref($if) ne 'HASH';
        my $mac = lc($if->{address} // '');
        next if !$mac || $mac eq '00:00:00:00:00:00';
        foreach my $a (@{ $if->{addr_info} // [] }) {
            my $ip = $a->{local} // next;
            next if _ip_ignored($ip);
            push @{ $res{$mac} }, "$ip/" . ($a->{prefixlen} // '') if @{ $res{$mac} // [] } < 64;
        }
    }
    return (\%res, '');
}

# One row per guest network interface (or one empty row for guests without NICs) of
# this node. Shared by ip-overview and guest-ips.
#   live_status: agent | agent-off | agent-error | lxc | stopped
#   effective_ip: the static configured IPv4, or the live IPv4 if the config says
#                 dhcp/auto/manual/empty; effective_source: config | live | ''
sub _ip_guest_rows {
    my ($node, %opt) = @_;
    my $vmlist = PVE::Cluster::get_vmlist() // {};
    my $rpcenv = PVE::RPCEnvironment::get();
    my $user = $rpcenv->get_user();
    # Live queries run one guest after another: cap the total time, so slow or hostile guest
    # agents cannot keep the API worker busy for minutes.
    my $deadline = time() + ($opt{budget} // 60);
    my $skipped = 'skipped: time limit of this overview reached';
    my @rows;

    foreach my $vmid (sort { $a <=> $b } keys %{ $vmlist->{ids} // {} }) {
        my $vm = $vmlist->{ids}->{$vmid};
        next if ($vm->{node} // '') ne $node;
        next if !$rpcenv->check($user, "/vms/$vmid", ['VM.Audit'], 1); # like the PVE resource tree
        my $type = $vm->{type} // '';
        next if $type ne 'qemu' && $type ne 'lxc';
        my $cfg = _guest_config_lines($type, $vmid);
        my $name = $type eq 'qemu' ? ($cfg->{name} // '') : ($cfg->{hostname} // '');

        my ($running, $live, $live_status, $live_error) = (0, {}, 'stopped', '');
        if ($type eq 'qemu') {
            $running = _qemu_running($vmid);
            if (!$running) {
                $live_status = 'stopped';
            } elsif (!_qemu_agent_enabled($cfg)) {
                $live_status = 'agent-off';
            } elsif (time() > $deadline) {
                ($live_status, $live_error) = ('agent-error', $skipped);
            } else {
                ($live, $live_error) = _qemu_agent_ips($vmid, $opt{agent_timeout});
                $live_status = $live_error ne '' ? 'agent-error' : 'agent';
            }
        } else {
            $running = _lxc_info($vmid);
            if ($running) {
                ($live, $live_error) = time() > $deadline ? ({}, $skipped) : _lxc_live_ips($vmid);
                $live_status = 'lxc';
            }
        }

        my $found = 0;
        foreach my $key (sort { ($a =~ /(\d+)/)[0] <=> ($b =~ /(\d+)/)[0] } grep { /^net\d+$/ } keys %$cfg) {
            my $net = _parse_kv_list($cfg->{$key});
            my ($mac, $cfg_ip) = ('', '');
            if ($type eq 'qemu') {
                foreach my $m (qw(virtio e1000 e1000e rtl8139 vmxnet3)) {
                    $mac = $net->{$m}, last if $net->{$m};
                }
                (my $n = $key) =~ s/^net//;
                my $ipc = _parse_kv_list($cfg->{"ipconfig$n"} // '');
                $cfg_ip = join(' ', grep { $_ } ($ipc->{ip}, $ipc->{ip6}));
            } else {
                $mac = $net->{hwaddr} // '';
                $cfg_ip = join(' ', grep { $_ } ($net->{ip}, $net->{ip6}));
            }
            my $live_ips = $live->{lc($mac)} // [];

            my ($eff, $eff_src) = ('', '');
            my ($static4) = grep { _is_ipv4($_) } split(/\s+/, $cfg_ip);
            if ($static4) {
                ($eff, $eff_src) = ($static4, 'config');
            } else {
                my ($live4) = grep { _is_ipv4($_) } @$live_ips;
                ($eff, $eff_src) = ($live4, 'live') if $live4;
            }

            push @rows, {
                vmid => int($vmid), name => $name, type => $type, running => $running ? 1 : 0,
                net => $key, bridge => $net->{bridge} // '', vlan => $net->{tag} // '',
                mac => uc($mac), config_ip => $cfg_ip, live_ips => $live_ips,
                firewall => $net->{firewall} ? 1 : 0,
                live_status => $live_status, live_error => $live_error,
                effective_ip => $eff, effective_source => $eff_src,
            };
            $found = 1;
        }
        push @rows, { vmid => int($vmid), name => $name, type => $type, running => $running ? 1 : 0,
            net => '', bridge => '', vlan => '', mac => '', config_ip => '', live_ips => [], firewall => 0,
            live_status => $live_status, live_error => $live_error, effective_ip => '', effective_source => '' }
            if !$found;
    }
    return \@rows;
}

__PACKAGE__->register_method({
    name      => 'ip_overview',
    path      => 'ip-overview',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # guest agent / lxc-info / nsenter need root
    description => 'IP addresses of all guests of this node (configured, live and effective) and of the host, with duplicate detection.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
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
        my $rows = _ip_guest_rows($param->{node});
        my $host = _host_ipv4_ifaces();

        # duplicate detection (address without prefix)
        my %seen;
        my $addrs_of = sub {
            my ($r) = @_;
            my @a = map { _ip_noprefix($_) } grep { $_ && !/^(?:dhcp|auto|manual)$/i } (split(/\s+/, $r->{config_ip} // ''), @{ $r->{live_ips} });
            my %u = map { $_ => 1 } @a;
            return keys %u;
        };
        foreach my $r (@$rows) { push @{ $seen{$_} }, "$r->{vmid}" foreach $addrs_of->($r); }
        foreach my $h (@$host) { push @{ $seen{_ip_noprefix($_)} }, "host:$h->{name}" foreach @{ $h->{ips} }; }
        foreach my $r (@$rows) {
            my @dups = grep { my %o = map { $_ => 1 } @{ $seen{$_} }; scalar(keys %o) > 1 } $addrs_of->($r);
            $r->{duplicate} = join(' ', @dups);
        }

        return { guests => $rows, host => $host };
    },
});

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/guest-ips
# Light variant for pickers (e.g. the port forward dialog)
# ============================================================
__PACKAGE__->register_method({
    name      => 'guest_ips',
    path      => 'guest-ips',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # guest agent / lxc-info / nsenter need root
    description => 'Guests of this node with their usable IPv4 addresses (configured or live), optionally filtered by bridge.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            bridge => {
                type => 'string', optional => 1, maxLength => 15, pattern => '[A-Za-z][A-Za-z0-9_.\-]{0,14}',
                description => 'Only list addresses of interfaces attached to this bridge.',
            },
        },
    },
    returns => { type => 'array' },
    code => sub {
        my ($param) = @_;
        my $bridge = $param->{bridge} // '';
        my $rows = _ip_guest_rows($param->{node}, agent_timeout => 4, budget => 20);
        my (@order, %guests);
        foreach my $r (@$rows) {
            my $g = $guests{$r->{vmid}};
            if (!$g) {
                $g = $guests{$r->{vmid}} = { vmid => int($r->{vmid}), name => $r->{name}, type => $r->{type},
                    running => $r->{running}, live_status => $r->{live_status}, live_error => $r->{live_error}, ips => [] };
                push @order, $r->{vmid};
            }
            next if $bridge ne '' && $r->{bridge} ne $bridge;
            my %have;
            my @cand = ((map { [$_, 'config'] } grep { _is_ipv4($_) } split(/\s+/, $r->{config_ip})),
                        (map { [$_, 'live'] } grep { _is_ipv4($_) } @{ $r->{live_ips} }));
            foreach my $c (@cand) {
                my $ip = _ip_noprefix($c->[0]);
                next if $have{$ip}++;
                push @{ $g->{ips} }, { ip => $ip, source => $c->[1], bridge => $r->{bridge}, net => $r->{net} };
            }
        }
        return [ map { $guests{$_} } @order ];
    },
});

# ################################################################
# MODULE: Disk Health
# ################################################################

sub _smart_attr {
    my ($table, @ids) = @_;
    foreach my $a (@{ $table // [] }) {
        next if ref($a) ne 'HASH';
        foreach my $id (@ids) {
            return $a if ($a->{id} // -1) == $id;
        }
    }
    return undef;
}

sub _disk_smart {
    my ($dev, $rota) = @_;
    my $json = '';
    run_command(['smartctl', '-j', '-a', '-n', 'standby', "/dev/$dev"],
        outfunc => sub { $json .= $_[0]; }, errfunc => sub {}, noerr => 1, timeout => 30);
    my $s = eval { decode_json($json) } // {};
    my $res = { health => 'UNKNOWN', warnings => [] };
    my $msgs = join(' ', map { $_->{string} // '' } @{ $s->{smartctl}->{messages} // [] });
    if ($msgs =~ /STANDBY/i) {
        $res->{health} = 'STANDBY';
        return $res;
    }
    if (ref($s->{smart_status}) eq 'HASH' && defined($s->{smart_status}->{passed})) {
        $res->{health} = $s->{smart_status}->{passed} ? 'PASSED' : 'FAILED';
    }
    $res->{temperature} = $s->{temperature}->{current} if ref($s->{temperature}) eq 'HASH';
    $res->{power_on_hours} = $s->{power_on_time}->{hours} if ref($s->{power_on_time}) eq 'HASH';

    my $w = $res->{warnings};
    my $table = (ref($s->{ata_smart_attributes}) eq 'HASH') ? $s->{ata_smart_attributes}->{table} : undef;
    if ($table) {
        my %names = (5 => 'reallocated sectors', 197 => 'pending sectors', 198 => 'uncorrectable sectors');
        foreach my $id (5, 197, 198) {
            my $a = _smart_attr($table, $id) or next;
            my $raw = $a->{raw}->{value} // 0;
            $res->{"attr_$id"} = $raw;
            push @$w, "$raw $names{$id}" if $raw > 0;
        }
        # SSD wear: remaining life in normalized value of 177/231/233/202
        if (my $a = _smart_attr($table, 177, 231, 233, 202)) {
            $res->{wearout} = 100 - ($a->{value} // 100) if defined($a->{value}) && $a->{value} <= 100;
        }
    }
    if (ref(my $nv = $s->{nvme_smart_health_information_log}) eq 'HASH') {
        $res->{wearout} = $nv->{percentage_used} if defined($nv->{percentage_used});
        $res->{media_errors} = $nv->{media_errors} // 0;
        push @$w, "$nv->{media_errors} media errors" if ($nv->{media_errors} // 0) > 0;
        push @$w, "critical warning $nv->{critical_warning}" if ($nv->{critical_warning} // 0) != 0;
        push @$w, "spare $nv->{available_spare}%" if defined($nv->{available_spare}) && defined($nv->{available_spare_threshold})
            && $nv->{available_spare} <= $nv->{available_spare_threshold};
    }
    push @$w, "wearout $res->{wearout}%" if defined($res->{wearout}) && $res->{wearout} >= 80;
    my $tmax = $rota ? 55 : 70;
    push @$w, "temperature $res->{temperature} C" if defined($res->{temperature}) && $res->{temperature} >= $tmax;
    unshift @$w, 'SMART self-assessment FAILED' if $res->{health} eq 'FAILED';
    return $res;
}

__PACKAGE__->register_method({
    name      => 'disk_health',
    path      => 'disk-health',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # smartctl / zpool need root
    description => 'SMART summary of all disks (sleeping disks are not woken up) and ZFS pool health.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => { type => 'object' },
    code => sub {
        my $json = '';
        run_command(['lsblk', '-J', '-d', '-b', '-o', 'NAME,TYPE,SIZE,MODEL,SERIAL,ROTA,TRAN'],
            outfunc => sub { $json .= $_[0]; }, timeout => 10);
        my $devs = (eval { decode_json($json) } // {})->{blockdevices} // [];
        my $have_smart = -x '/usr/sbin/smartctl' || -x '/sbin/smartctl';

        my @disks;
        foreach my $d (@$devs) {
            next if ($d->{type} // '') ne 'disk';
            next if $d->{name} =~ /^(?:loop|zram|rbd|nbd|zd|dm-)/;
            my $rota = $d->{rota} ? 1 : 0; # JSON true/false or "1"/"0"
            my $info = {
                dev => "/dev/$d->{name}", model => $d->{model} // '', serial => $d->{serial} // '',
                size => int($d->{size} // 0), type => ($d->{tran} // '') eq 'nvme' ? 'nvme' : ($rota ? 'hdd' : 'ssd'),
                health => 'UNKNOWN', warnings => [],
            };
            if ($have_smart) {
                my $s = eval { _disk_smart($d->{name}, $rota) };
                $info = { %$info, %$s } if $s;
            }
            push @disks, $info;
        }

        my @pools;
        if (-x '/sbin/zpool' || -x '/usr/sbin/zpool') {
            eval {
                run_command(['zpool', 'list', '-H', '-p', '-o', 'name,health,size,alloc,free,frag,cap'], outfunc => sub {
                    my ($name, $health, $size, $alloc, $free, $frag, $cap) = split(/\t/, $_[0]);
                    push @pools, { name => $name, health => $health, size => $size + 0, alloc => $alloc + 0,
                        free => $free + 0, frag => $frag, cap => $cap };
                }, errfunc => sub {}, timeout => 15);
            };
            foreach my $p (@pools) {
                my ($scan, $errors) = ('', '');
                eval {
                    run_command(['zpool', 'status', $p->{name}], outfunc => sub {
                        $scan = $1 if $_[0] =~ /^\s*scan:\s*(.*)$/;
                        $errors = $1 if $_[0] =~ /^\s*errors:\s*(.*)$/;
                    }, errfunc => sub {}, timeout => 15);
                };
                $p->{scan} = $scan;
                $p->{errors} = $errors;
            }
        }

        return { disks => \@disks, pools => \@pools, smartctl => $have_smart ? 1 : 0 };
    },
});

# ################################################################
# MODULE: Certificates
# ################################################################

sub _cert_row {
    my ($source, $name, $file) = @_;
    my $info = eval { PVE::Certificate::get_certificate_info($file) };
    return { source => $source, name => $name, file => $file, error => "$@" =~ s/\s+$//r } if !$info;
    my $notafter = $info->{notafter};
    return {
        source   => $source,
        name     => $name,
        file     => $file,
        subject  => $info->{subject} // '',
        issuer   => $info->{issuer} // '',
        domains  => join(', ', @{ $info->{san} // [] }),
        notafter => $notafter,
        days_left => defined($notafter) ? int(($notafter - time()) / 86400) : undef,
    };
}

__PACKAGE__->register_method({
    name      => 'certificates',
    path      => 'certificates',
    method    => 'GET',
    protected => 1, # NPMplus API via pct exec needs root
    description => 'Expiry overview: PVE certificates of all cluster nodes and the certificates of the NPMplus that serves this node.',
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
        local $PROXY_NODE = $param->{node};
        my @rows;

        if (opendir(my $dh, '/etc/pve/nodes')) {
            foreach my $n (sort grep { !/^\./ } readdir($dh)) {
                my $dir = "/etc/pve/nodes/$n";
                next if !-d $dir;
                if (-f "$dir/pveproxy-ssl.pem") {
                    push @rows, _cert_row('PVE', "$n (custom/ACME)", "$dir/pveproxy-ssl.pem");
                }
                push @rows, _cert_row('PVE', "$n (self-signed)", "$dir/pve-ssl.pem") if -f "$dir/pve-ssl.pem";
            }
            closedir($dh);
        }
        push @rows, _cert_row('PVE', 'Cluster root CA', '/etc/pve/pve-root-ca.pem') if -f '/etc/pve/pve-root-ca.pem';

        my $npm_note = '';
        my $ctid = _proxy_get_ctid();
        if ($ctid) {
            my $vm = (PVE::Cluster::get_vmlist() // {})->{ids}->{$ctid};
            my $owner = $vm ? ($vm->{node} // '') : '';
            if ($owner ne PVE::INotify::nodename()) {
                $npm_note = "NPMplus certificates: open this tab on node $owner (CT $ctid runs there).";
            } else {
                my $certs = eval { _npm_api('GET', '/nginx/certificates') };
                if (my $err = $@) {
                    $npm_note = "NPMplus certificates not available: $err";
                    $npm_note =~ s/\s+$//;
                }
                foreach my $c (ref($certs) eq 'ARRAY' ? @$certs : ()) {
                    next if ref($c) ne 'HASH';
                    my $exp;
                    if (($c->{expires_on} // '') =~ /^(\d{4})-(\d\d)-(\d\d)[ T](\d\d):(\d\d):(\d\d)/) {
                        require Time::Local;
                        $exp = eval { Time::Local::timegm($6, $5, $4, $3, $2 - 1, $1) };
                    }
                    push @rows, {
                        source => 'NPMplus', name => $c->{nice_name} // "#$c->{id}",
                        domains => join(', ', @{ $c->{domain_names} // [] }),
                        issuer => $c->{provider} // '', subject => '', file => '',
                        notafter => $exp, days_left => defined($exp) ? int(($exp - time()) / 86400) : undef,
                    };
                }
            }
        }

        return { certificates => \@rows, note => $npm_note };
    },
});

# ################################################################
# MODULE: Plugin Update (GitHub Releases)
# ################################################################

# Keep in sync with install.sh PLUGIN_VERSION, metadata.json and PVE.homelab.version (00-HomelabCommon.js).
our $PLUGIN_VERSION = '0.14.0';

my $UPDATE_REPO      = 'Hotte512/hotte-pve-tools';
my $UPDATE_PACKAGE   = 'hotte-pve-tools';
my $UPDATE_CACHE_DIR = '/var/cache/hotte-pve-tools';
my $UPDATE_CACHE     = "$UPDATE_CACHE_DIR/update.json";
my $UPDATE_LOCK      = "$UPDATE_CACHE_DIR/update.lock";
my $UPDATE_TTL_OK    = 24 * 3600;  # successful check: at most once a day
my $UPDATE_TTL_ERR   = 3600;       # failed check (e.g. private repo): retry after an hour
my $UPDATE_TTL_BG    = 20 * 3600;  # daily timer (hotte-pve-tools-update-check.timer, random time of day)
my $UPDATE_VER_RE    = qr/[0-9]+\.[0-9]+\.[0-9]+(?:[-~.][0-9A-Za-z.]+)?/;
my $UPDATE_CHANNEL_FILE = '/etc/pve/homelab-tools/update-channel.json';

# ============================================================
# GET /api2/json/nodes/{node}/homelab-tools/plugin-update
# ============================================================
__PACKAGE__->register_method({
    name      => 'plugin_update_info',
    path      => 'plugin-update',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # writes the cache below /var/cache
    description => 'Installed plugin version and the latest GitHub release (cached for 24 h).',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node  => get_standard_option('pve-node'),
            force => {
                type        => 'boolean',
                optional    => 1,
                default     => 0,
                description => 'Ignore the cache and ask GitHub now.',
            },
            background => {
                type        => 'boolean',
                optional    => 1,
                default     => 0,
                description => 'Call of the daily timer (hotte-pve-tools-update-check.timer): asks GitHub only if '
                    . 'the background check is switched on (auto_check) and the cache is older than 20 hours.',
            },
        },
    },
    returns => {
        type       => 'object',
        properties => {
            installed        => { type => 'string' },
            latest           => { type => 'string', optional => 1 },
            update_available => { type => 'boolean' },
            release_url      => { type => 'string', optional => 1 },
            published_at     => { type => 'string', optional => 1 },
            deb_url          => { type => 'string', optional => 1 },
            sums_url         => { type => 'string', optional => 1, description => 'SHA256SUMS of the release' },
            checked_at       => { type => 'integer', optional => 1, description => 'Epoch of the last check' },
            error            => { type => 'string', optional => 1, description => 'Why the check was not possible' },
            install_method   => { type => 'string', description => 'deb or manual (install.sh)' },
            channel          => { type => 'string', description => 'stable or beta (pre-releases included)' },
            prerelease       => { type => 'boolean', description => 'The latest release of the channel is a pre-release' },
            notes            => { type => 'string', optional => 1, description => 'Release notes of the latest release (markdown, max. 30000 characters)' },
            usage_ping       => { type => 'boolean', description => 'Anonymous usage count is on (download of the release asset "ping" with the daily check)' },
            auto_check       => { type => 'boolean', description => 'Daily update check in the background (systemd timer) is on' },
        },
    },
    code => sub {
        my ($param) = @_;
        return _plugin_update_info($param->{force}, $param->{background});
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/plugin-update
# ============================================================
__PACKAGE__->register_method({
    name      => 'plugin_update_install',
    path      => 'plugin-update',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Download the latest release .deb from GitHub and install it on this node (Worker-Task). Root only.',
    # installs a package as root from the internet -> root@pam only (Sys.Modify is not enough)
    permissions => { check => ['perm', '/nodes/{node}', ['Sys.Modify']] },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
        },
    },
    returns => { type => 'string', description => 'UPID of the update task' },
    code => sub {
        my ($param) = @_;

        my $rpcenv   = PVE::RPCEnvironment::get();
        my $authuser = $rpcenv->get_user();
        my $node     = $param->{node};
        _require_root_pam('install plugin updates');

        # fail early (with a normal API error) for the obvious cases
        my $pre = _plugin_update_info(0);
        die "The plugin was installed with install.sh (no .deb package), so it cannot be updated automatically. "
            . "Download the new version from https://github.com/$UPDATE_REPO/releases and run 'bash install.sh install', "
            . "or install the .deb package once - later updates then work from the GUI.\n"
            if $pre->{install_method} ne 'deb';
        _check_apt_ready($node);

        my $worker = sub {
            my $upid = shift;
            mkdir($UPDATE_CACHE_DIR);
            PVE::Tools::lock_file($UPDATE_LOCK, 10, sub {
                my $info = _plugin_update_info(1);
                die "Update check failed: $info->{error}\n" if $info->{error};
                die "Version $info->{installed} is already the latest.\n" if !$info->{update_available};
                my $url = _untaint_re($info->{deb_url}, qr{https://github\.com/\Q$UPDATE_REPO\E/releases/download/[A-Za-z0-9._+~-]+/\Q$UPDATE_PACKAGE\E_[A-Za-z0-9._+~-]+_all\.deb},
                    'download URL of the release');
                my $latest = _untaint_re($info->{latest}, $UPDATE_VER_RE, 'release version');
                my ($file) = $url =~ m{/([^/]+)\z};
                # without checksums nothing is installed (releases since 0.10.1 carry SHA256SUMS)
                die "The release has no SHA256SUMS file, the download cannot be verified. Install the .deb by hand.\n"
                    if !$info->{sums_url};
                my $sums_url = _untaint_re($info->{sums_url},
                    qr{https://github\.com/\Q$UPDATE_REPO\E/releases/download/[A-Za-z0-9._+~-]+/SHA256SUMS}, 'checksum URL');

                print "installed: $info->{installed}, latest: $latest\n";
                my $dir = File::Temp::tempdir('/var/tmp/hotte-pve-tools-update-XXXXXX', CLEANUP => 1);
                chmod(0755, $dir); # apt downloads as user _apt
                my $path = "$dir/$file";

                print "downloading $url\n";
                _http_get($url, $path);
                chmod(0644, $path);

                # checksum from the release's SHA256SUMS (detects broken or swapped downloads;
                # it comes from the same GitHub release, so it is no signature)
                print "downloading $sums_url\n";
                _http_get($sums_url, "$dir/SHA256SUMS");
                my $have = _verify_sha256sums("$dir/SHA256SUMS", $file, $path);
                print "checksum OK: sha256 $have\n";

                # sanity checks before anything is installed
                my %field;
                foreach my $f (qw(Package Version Architecture)) {
                    run_command(['dpkg-deb', '-f', $path, $f], outfunc => sub { $field{$f} = $_[0]; }, timeout => 30);
                }
                die "Downloaded file is not the expected package (Package: " . ($field{Package} // '?') . ").\n"
                    if ($field{Package} // '') ne $UPDATE_PACKAGE;
                # pre-release tag v1.2.3-rc1 = package version 1.2.3~rc1 (sorts below 1.2.3 in dpkg)
                (my $want = $latest) =~ s/-/~/;
                die "Downloaded package has version " . ($field{Version} // '?') . ", expected $want.\n"
                    if ($field{Version} // '') ne $want;
                die "Downloaded package has architecture " . ($field{Architecture} // '?') . ", expected all.\n"
                    if ($field{Architecture} // '') ne 'all';
                print "verified: $field{Package} $field{Version} ($field{Architecture})\n\n";

                local $ENV{DEBIAN_FRONTEND} = 'noninteractive';
                local $ENV{NONINTERACTIVE}  = '1';
                local $ENV{PATH} = '/usr/sbin:/usr/bin:/sbin:/bin';
                my $print = sub { print "$_[0]\n"; };
                print "apt-get install $file\n";
                # pvedaemon uses KillMode=control-group: a restart kills this worker and everything it started.
                # So apt runs in an own transient unit (the installation always finishes), and the package is
                # told not to restart the services (HOTTE_DEFER_RESTART=1, install.sh >= 0.11.2). This task
                # restarts them itself through a short timer once it has ended, so it ends with OK.
                # No --pipe: apt/dpkg must not write into this worker's pipe, which closes if the worker dies
                # (SIGPIPE would abort dpkg). Their output goes to the journal and is copied into this log.
                # Older packages ignore HOTTE_DEFER_RESTART and restart in postinst (task ends with 'received
                # interrupt', the installation still finishes).
                my $unit = 'hotte-pve-tools-update-' . time();
                print "running in unit $unit (log: journalctl -u $unit)\n\n";
                my $err;
                eval {
                    run_command(['systemd-run', "--unit=$unit", '--wait', '--collect', '--quiet',
                            '-p', 'StandardOutput=journal', '-p', 'StandardError=journal',
                            # if the worker gets killed, File::Temp cannot clean up: let the unit do it
                            '-p', "ExecStopPost=/bin/rm -rf $dir",
                            '-E', 'DEBIAN_FRONTEND=noninteractive', '-E', 'NONINTERACTIVE=1',
                            '-E', 'HOTTE_DEFER_RESTART=1',
                            'apt-get', 'install', '-y', '-o', 'Dpkg::Options::=--force-confold', $path],
                        outfunc => $print, errfunc => $print, timeout => 600);
                };
                $err = $@;
                eval {
                    run_command(['journalctl', '-u', $unit, '-o', 'cat', '--no-pager'],
                        outfunc => $print, errfunc => sub {}, timeout => 30);
                };

                # restart after this task has ended (also after an error: files may have changed)
                my $runit = 'hotte-pve-tools-restart-' . time();
                eval {
                    run_command(['systemd-run', "--unit=$runit", '--on-active=5', '--timer-property=AccuracySec=1s', '--collect', '--quiet',
                            '--description=Hotte Lab Tools: restart after update',
                            '/bin/systemctl', 'restart', 'pvedaemon.service', 'pveproxy.service'], timeout => 30);
                };
                if (my $rerr = $@) {
                    warn "could not schedule the restart of pvedaemon/pveproxy: $rerr";
                    print "Restart them by hand: systemctl restart pvedaemon pveproxy\n";
                } else {
                    print "\npvedaemon and pveproxy restart in 5 seconds (unit $runit).\n";
                }
                die $err if $err;

                my $now = '?';
                run_command(['dpkg-query', '-W', '-f', '${Version}', $UPDATE_PACKAGE], outfunc => sub { $now = $_[0]; }, timeout => 30);
                print "Installed version is now $now.\n";
                print "Wait a few seconds, then reload the browser (Ctrl+Shift+R) to load the new GUI files.\n";
                print "Cluster: this updated node '$node' only - repeat on every other node.\n";
            });
            die $@ if $@;
        };

        return $rpcenv->fork_worker('homelabupdate', $node, $authuser, $worker);
    },
});

# ============================================================
# POST /api2/json/nodes/{node}/homelab-tools/plugin-update-channel
# ============================================================
__PACKAGE__->register_method({
    name      => 'plugin_update_channel',
    path      => 'plugin-update-channel',
    method    => 'POST',
    protected => 1, # writes below /etc/pve
    description => 'Update settings for all nodes: channel stable (final releases) or beta (pre-releases too), '
        . 'anonymous usage count on/off, daily background check on/off. Root only.',
    permissions => { check => ['perm', '/', ['Sys.Modify']] },
    parameters => {
        additionalProperties => 0,
        properties => {
            node    => get_standard_option('pve-node'),
            channel => { type => 'string', enum => ['stable', 'beta'], optional => 1 },
            usage_ping => {
                type => 'boolean', optional => 1,
                description => 'Count this installation anonymously (download of the release asset "ping" with the daily check).',
            },
            auto_check => {
                type => 'boolean', optional => 1,
                description => 'Check for updates once a day in the background (systemd timer). Off: only when the overview page is opened.',
            },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        # decides which packages the 1-click update installs as root -> same restriction as the update
        _require_root_pam('change the update settings');
        my @keys = grep { defined($param->{$_}) } qw(channel usage_ping auto_check);
        die "Nothing to change (channel, usage_ping or auto_check).\n" if !@keys;
        mkdir($PROXY_CONFIG_DIR, 0755) if !-d $PROXY_CONFIG_DIR;
        my $cfg;
        PVE::Cluster::cfs_lock_domain($PROXY_LOCK_DOMAIN, 10, sub {
            # rebuild from known keys only (values from the file are tainted and not trusted)
            my $old = _update_settings();
            my $bool = sub { (defined($_[0]) && !$_[0]) ? JSON::false : JSON::true }; # missing = on
            $cfg = {
                channel    => (($old->{channel} // '') eq 'beta' ? 'beta' : 'stable'),
                usage_ping => $bool->($old->{usage_ping}),
                auto_check => $bool->($old->{auto_check}),
            };
            $cfg->{channel} = $param->{channel} if defined($param->{channel});
            foreach my $k (qw(usage_ping auto_check)) {
                $cfg->{$k} = $param->{$k} ? JSON::true : JSON::false if defined($param->{$k});
            }
            PVE::Tools::file_set_contents($UPDATE_CHANNEL_FILE, encode_json($cfg));
        });
        die $@ if $@;
        my %text = (
            channel => $cfg->{channel} eq 'beta'
                ? 'Update channel: beta. Pre-releases are offered as updates (for testing, all nodes of the cluster).'
                : 'Update channel: stable. Only final releases are offered.',
            usage_ping => 'Anonymous usage count: ' . ($cfg->{usage_ping} ? 'on' : 'off') . ' (all nodes of the cluster).',
            auto_check => 'Daily update check in the background: ' . ($cfg->{auto_check} ? 'on' : 'off') . ' (all nodes of the cluster).',
        );
        return {
            success => 1, channel => $cfg->{channel},
            usage_ping => $cfg->{usage_ping} ? 1 : 0, auto_check => $cfg->{auto_check} ? 1 : 0,
            message => join(' ', map { $text{$_} } @keys),
        };
    },
});

# ---- Plugin update helpers ----

# Compare the SHA-256 of $path with the entry for $file in a sha256sum-style list. Dies unless they match.
sub _verify_sha256sums {
    my ($sums_file, $file, $path) = @_;
    my $want;
    foreach my $line (split(/\n/, file_get_contents($sums_file, 64 * 1024))) {
        $want = lc($1) if $line =~ /^([0-9A-Fa-f]{64})\s+\*?\Q$file\E\s*$/;
    }
    die "SHA256SUMS of the release has no entry for $file.\n" if !$want;
    my $have = Digest::SHA->new(256)->addfile($path, 'b')->hexdigest;
    die "Checksum mismatch for $file (expected $want, got $have) - nothing installed.\n" if $have ne $want;
    return $have;
}

# "1.2.3" / "1.2.3-rc1" -> sortable parts; a pre-release suffix sorts below the plain release
sub _version_cmp {
    my ($va, $vb) = @_;
    my $parse = sub {
        my ($v) = @_;
        $v =~ s/^v//;
        my ($core, $pre) = split(/[-~]/, $v, 2);
        return ([map { int($_) } split(/\./, $core // '0')], $pre);
    };
    my ($pa, $prea) = $parse->($va);
    my ($pb, $preb) = $parse->($vb);
    for my $i (0 .. 2) {
        my $c = ($pa->[$i] // 0) <=> ($pb->[$i] // 0);
        return $c if $c;
    }
    return 0 if !defined($prea) && !defined($preb);
    return 1 if !defined($prea);
    return -1 if !defined($preb);
    # alpha1 < beta1 < rc1 < rc2 < rc10
    my ($wa, $na) = $prea =~ /^([A-Za-z.]*)(\d*)/;
    my ($wb, $nb) = $preb =~ /^([A-Za-z.]*)(\d*)/;
    return ($wa cmp $wb) || (($na eq '' ? 0 : $na) <=> ($nb eq '' ? 0 : $nb)) || ($prea cmp $preb);
}

sub _plugin_install_method {
    my $status = '';
    eval {
        PVE::Tools::run_command(['dpkg-query', '-W', '-f', '${Status}', $UPDATE_PACKAGE],
            outfunc => sub { $status .= $_[0]; }, errfunc => sub {}, noerr => 1, timeout => 10);
    };
    return $status =~ /ok installed/ ? 'deb' : 'manual';
}

# Message for the output of a failed 'apt-get check' (LC_ALL=C).
sub _apt_problem {
    my ($out, $node) = @_;
    if ($out =~ /dpkg was interrupted/) {
        return "An earlier package installation or system update on node '$node' was interrupted, so apt cannot install "
            . "anything there. Nothing was downloaded or changed. Log in to the node with SSH (not the web shell, it can "
            . "disconnect), do not reboot before this is repaired, and run 'dpkg --configure -a'. Then start the update again.";
    }
    if ($out =~ /Could not get lock|Unable to (?:acquire|lock)/) {
        return "Another package installation or system update is running on node '$node'. Nothing was downloaded or "
            . "changed. Wait until it has finished, then start the update again.";
    }
    $out =~ s/\s+/ /g;
    return "apt reports a problem with the packages on node '$node', please repair it first. Nothing was downloaded or "
        . "changed. Message of apt: " . substr($out, 0, 500);
}

# Before an update: would apt install anything at all? 'apt-get check' takes the same locks as an installation and
# fails for an interrupted dpkg, a running apt/dpkg and broken dependencies. It changes no packages.
sub _check_apt_ready {
    my ($node) = @_;
    my $out = '';
    my $add = sub { $out .= "$_[0]\n" if length($out) < 4000; };
    my $rc = eval {
        run_command(['/usr/bin/env', 'LC_ALL=C', 'apt-get', 'check', '-qq'],
            outfunc => $add, errfunc => $add, noerr => 1, timeout => 20);
    };
    if (my $err = $@) {
        warn "apt-get check before the plugin update failed: $err"; # the installation itself reports problems too
        return;
    }
    die _apt_problem($out, $node) . "\n" if $rc;
}

sub _plugin_installed_version {
    my ($method) = @_;
    if ($method eq 'deb') {
        my $v = '';
        eval {
            PVE::Tools::run_command(['dpkg-query', '-W', '-f', '${Version}', $UPDATE_PACKAGE],
                outfunc => sub { $v .= $_[0]; }, errfunc => sub {}, noerr => 1, timeout => 10);
        };
        return $1 if $v =~ /^($UPDATE_VER_RE)\z/;
    }
    return $PLUGIN_VERSION;
}

# HTTPS download with curl (generic User-Agent, timeout, Datacenter http_proxy if set).
# Returns the HTTP status code; the body goes to $outfile or is returned as 2nd value.
sub _http_get {
    my ($url, $outfile) = @_;
    my @cmd = ('curl', '-sS', '-L', '--max-time', ($outfile ? 300 : 15), '--connect-timeout', 10,
        '-A', "hotte-pve-tools/$PLUGIN_VERSION", '-H', 'Accept: application/vnd.github+json');
    my $proxy = eval { PVE::Cluster::cfs_read_file('datacenter.cfg')->{http_proxy} };
    push @cmd, '--proxy', $proxy if $proxy;
    my $body = '';
    my $code = '';
    if ($outfile) {
        push @cmd, '-f', '-o', $outfile, $url;
        run_command(\@cmd, outfunc => sub {}, errfunc => sub { print "$_[0]\n"; }, timeout => 320);
        return (200, '');
    }
    push @cmd, '-o', '-', '-w', "\n%{http_code}", $url;
    my $out = '';
    run_command(\@cmd, outfunc => sub { $out .= "$_[0]\n"; }, errfunc => sub {}, noerr => 1, timeout => 30);
    ($body, $code) = $out =~ /\A(.*)\n+([0-9]{3})\n?\z/s ? ($1, $2) : ('', 0);
    return ($code, $body);
}

# Settings in update-channel.json (cluster-wide): { channel, usage_ping, auto_check }
sub _update_settings {
    my $cfg = -f $UPDATE_CHANNEL_FILE ? eval { decode_json(file_get_contents($UPDATE_CHANNEL_FILE)) } : undef;
    return ref($cfg) eq "HASH" ? $cfg : {};
}

# Anonymous usage count (opt-out, default on): GitHub counts downloads of release assets. The daily
# automatic check downloads the 1-byte asset "ping" of the installed version's release (fallback: latest
# release). Nothing else is sent: no ID, hostname or configuration; only what every HTTPS request shows.
sub _usage_ping_enabled {
    my $v = _update_settings()->{usage_ping};
    return (defined($v) && !$v) ? 0 : 1;
}

# Daily update check in the background (systemd timer from install.sh), default on. Off = the timer does not
# contact GitHub; the check still runs when the overview page is opened.
sub _auto_check_enabled {
    my $v = _update_settings()->{auto_check};
    return (defined($v) && !$v) ? 0 : 1;
}

sub _usage_ping {
    my ($installed) = @_;
    return if !_usage_ping_enabled();
    my @urls;
    # dpkg version 1.2.3~rc1 = tag v1.2.3-rc1
    if (($installed // "") =~ /^([0-9]+\.[0-9]+\.[0-9]+)(?:[~-]((?:alpha|beta|rc)[0-9]+))?\z/) {
        push @urls, "https://github.com/$UPDATE_REPO/releases/download/v$1" . ($2 ? "-$2" : "") . "/ping";
    }
    push @urls, "https://github.com/$UPDATE_REPO/releases/latest/download/ping";
    my $proxy = eval { PVE::Cluster::cfs_read_file("datacenter.cfg")->{http_proxy} };
    foreach my $url (@urls) {
        my $ok = eval {
            my @cmd = ("curl", "-sS", "-L", "-f", "--max-time", 5, "--connect-timeout", 5,
                "-A", "hotte-pve-tools/$PLUGIN_VERSION", "-o", "/dev/null");
            push @cmd, "--proxy", $proxy if $proxy;
            run_command([@cmd, $url], outfunc => sub {}, errfunc => sub {}, timeout => 10);
            1;
        };
        return if $ok; # errors (offline, no asset) are ignored
    }
}

# Update channel (cluster-wide): 'stable' = final releases only (GitHub /releases/latest skips
# pre-releases), 'beta' = also pre-releases (v1.2.3-rc1 / -beta1 / -alpha1) for testing.
sub _update_channel {
    return (_update_settings()->{channel} // '') eq 'beta' ? 'beta' : 'stable';
}

# Ask GitHub for the newest release of the channel; returns
# { latest, prerelease, release_url, published_at, deb_url, sums_url } or { error }.
sub _fetch_latest_release {
    my ($channel) = @_;
    my $beta = ($channel // '') eq 'beta';
    my $api = "https://api.github.com/repos/$UPDATE_REPO/releases" . ($beta ? '?per_page=30' : '/latest');
    my ($code, $body) = eval { _http_get($api) };
    return { error => 'repository not reachable' } if $@ || !$code;
    # 404/403: private repository (or rate limit) - not an error of the plugin
    return { error => "repository not reachable (HTTP $code)" } if $code == 404 || $code == 403 || $code == 401;
    return { error => "unexpected answer from GitHub (HTTP $code)" } if $code != 200;

    my $data = eval { decode_json($body) };
    my $rel;
    if ($beta) {
        return { error => 'unexpected answer from GitHub (no JSON list)' } if ref($data) ne 'ARRAY';
        # newest version of all published releases, pre-releases included
        foreach my $r (@$data) {
            next if ref($r) ne 'HASH' || $r->{draft};
            my ($v) = (($r->{tag_name} // '') =~ /^v($UPDATE_VER_RE)\z/) or next;
            my ($best) = $rel ? (($rel->{tag_name} // '') =~ /^v(.*)\z/) : ();
            $rel = $r if !$rel || _version_cmp($v, $best) > 0;
        }
        return { error => 'no release with a version tag (vX.Y.Z)' } if !$rel;
    } else {
        $rel = $data;
        return { error => 'unexpected answer from GitHub (no JSON)' } if !$rel || ref($rel) ne 'HASH';
    }
    my ($ver) = (($rel->{tag_name} // '') =~ /^v($UPDATE_VER_RE)\z/);
    return { error => 'latest release has no version tag (vX.Y.Z)' } if !$ver;

    my $res = { latest => $ver, prerelease => $rel->{prerelease} ? 1 : 0 };
    # release notes (markdown, built by packaging/release-notes.sh): shown as text in the GUI, never as HTML
    $res->{notes} = substr($rel->{body}, 0, 30000) if defined($rel->{body}) && !ref($rel->{body}) && $rel->{body} =~ /\S/;
    $res->{release_url} = $rel->{html_url} if ($rel->{html_url} // '') =~ m{^https://github\.com/};
    $res->{published_at} = $rel->{published_at} if ($rel->{published_at} // '') =~ /^[0-9TZ:+-]+\z/;
    foreach my $a (@{ $rel->{assets} // [] }) {
        next if ($a->{name} // '') ne "${UPDATE_PACKAGE}_${ver}_all.deb";
        $res->{deb_url} = $a->{browser_download_url} if ($a->{browser_download_url} // '') =~ m{^https://github\.com/};
    }
    foreach my $a (@{ $rel->{assets} // [] }) {
        next if ($a->{name} // '') ne 'SHA256SUMS';
        $res->{sums_url} = $a->{browser_download_url} if ($a->{browser_download_url} // '') =~ m{^https://github\.com/};
    }
    return $res;
}

sub _plugin_update_info {
    my ($force, $background) = @_;

    my $method    = _plugin_install_method();
    my $installed = _plugin_installed_version($method);
    my $channel   = _update_channel();
    my $auto      = _auto_check_enabled();

    my $cache = eval { decode_json(file_get_contents($UPDATE_CACHE)) };
    $cache = undef if !$cache || ref($cache) ne 'HASH' || ($cache->{channel} // 'stable') ne $channel;
    my $age = $cache && $cache->{checked_at} ? time() - $cache->{checked_at} : undef;
    my $ttl = ($cache && $cache->{error}) ? $UPDATE_TTL_ERR : $UPDATE_TTL_OK;
    # the timer fires once a day at a random time: a slightly shorter TTL keeps it from skipping a day
    $ttl = $UPDATE_TTL_BG if $background && $ttl > $UPDATE_TTL_BG;
    my $due = $force || !defined($age) || $age < 0 || $age > $ttl;
    $due = 0 if $background && !$auto; # background check switched off: no connection to GitHub

    if ($due) {
        $cache = _fetch_latest_release($channel);
        $cache->{channel} = $channel;
        $cache->{checked_at} = time();
        eval {
            mkdir($UPDATE_CACHE_DIR);
            PVE::Tools::file_set_contents($UPDATE_CACHE, encode_json($cache), 0644);
        };
        warn "pve-homelab-tools: cannot write $UPDATE_CACHE: $@" if $@;
        # usage count only with the automatic daily check (not with "Check now" or the update task),
        # so each node counts at most about once a day
        eval { _usage_ping($installed) } if !$force && !$cache->{error};
    }

    my $res = {
        installed        => $installed,
        update_available => 0,
        install_method   => $method,
        checked_at       => int($cache->{checked_at} // 0),
        channel          => $channel,
        prerelease       => $cache->{prerelease} ? 1 : 0,
        usage_ping       => _usage_ping_enabled(),
        auto_check       => $auto,
    };
    $res->{$_} = "$cache->{$_}" foreach grep { defined($cache->{$_}) } qw(latest release_url published_at deb_url sums_url notes error);
    $res->{update_available} = 1
        if $res->{latest} && !$res->{error} && _version_cmp($res->{latest}, $installed) > 0;
    return $res;
}

# ################################################################
# MODULE: Plugin Docs (user manual and test status of the installed version)
#
# The installer copies the markdown files to $PLUGIN_DOCS_DIR; the GUI shows them in a
# window (offline, always the version that is installed on this node).
# ################################################################

my $PLUGIN_DOCS_DIR = '/usr/share/pve-manager/js/homelab/docs';
my %PLUGIN_DOCS = (
    'manual'      => 'MANUAL.md',
    'manual-de'   => 'HANDBUCH.md',
    'test-status' => 'TESTING-STATUS.md',
);

__PACKAGE__->register_method({
    name      => 'plugin_docs',
    path      => 'plugin-docs',
    method    => 'GET',
    proxyto   => 'node',
    description => 'Markdown text of a document shipped with the plugin (user manual, test status).',
    permissions => { user => 'all' },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            doc  => { type => 'string', enum => [sort keys %PLUGIN_DOCS] },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $file = "$PLUGIN_DOCS_DIR/$PLUGIN_DOCS{$param->{doc}}";
        die "document not installed: $param->{doc} (reinstall the plugin)\n" if !-f $file;
        my $raw = file_get_contents($file, 4 * 1024 * 1024);
        # files are UTF-8; decode so the JSON encoder does not encode the bytes twice
        my $copy = $raw; # decode() with a CHECK flag consumes its input
        my $text = eval { Encode::decode('UTF-8', $copy, Encode::FB_CROAK()) } // $raw;
        return { doc => $param->{doc}, version => $PLUGIN_VERSION, text => $text };
    },
});

# ################################################################
# MODULE: Community Scripts (catalog of community-scripts/ProxmoxVE, MIT)
#
# Read-only catalog. The plugin NEVER runs a script: it only builds the install
# command (as shown on the website) which the user copies into the node shell and
# reviews there. Sources:
#   index  = https://community-scripts.org/api/scripts-index (offered by the
#            maintainers for integrations after the full API was closed in
#            December 2026): slug, name, type, status, resources. Credit them.
#   github = file list of the GitHub repository (names and commands only).
# Details per script (website, upstream GitHub, tags, OS, ...) are read on demand
# from the header of the script itself (only parsed with regexes, never run).
# Parsing is tolerant: anything unexpected is skipped or defaulted, every string is
# length-limited and character-checked.
# ################################################################

my $CS_RAW       = 'https://raw.githubusercontent.com/community-scripts/ProxmoxVE/main';
my $CS_SITE      = 'https://community-scripts.org/scripts';
my $CS_INDEX     = 'https://community-scripts.org/api/scripts-index';
my $CS_LOGO      = 'https://cdn.jsdelivr.net/gh/selfhst/icons@main/webp';
my $CS_CACHE_DIR = '/var/cache/hotte-pve-tools';
my $CS_CACHE_IDX = "$CS_CACHE_DIR/community-scripts-index.json";
my $CS_CACHE_OLD = "$CS_CACHE_DIR/community-scripts.json"; # full catalog of the closed API (up to 0.13.0-rc6)
my $CS_CACHE_GH  = "$CS_CACHE_DIR/community-scripts-github.json";
my $CS_DETAILS   = "$CS_CACHE_DIR/community-scripts-details";
my $CS_GH_TREE   = 'https://api.github.com/repos/community-scripts/ProxmoxVE/git/trees/main?recursive=1';
my $CS_GH_REPO   = 'https://github.com/community-scripts/ProxmoxVE';
my $CS_TTL       = 24 * 3600;      # catalog cache lifetime
my $CS_DETAILS_TTL = 7 * 24 * 3600; # script header cache lifetime
my $CS_MIN_FORCE = 60;             # force=1 is ignored if the cache is younger than this (rate limit)
my %CS_TYPE_DIR = (lxc => 'ct', vm => 'vm', pve => 'tools/pve', addon => 'tools/addon', turnkey => 'turnkey');
my %CS_TYPE_LABEL = (lxc => 'LXC containers', vm => 'Virtual machines', turnkey => 'TurnKey', pve => 'PVE tools', addon => 'Add-ons');
my $CS_SLUG_RE = qr/^[a-z0-9][a-z0-9._-]{0,99}$/;

# Printable string, no control characters, at most $max characters.
sub _cs_str {
    my ($v, $max) = @_;
    return '' if !defined($v) || ref($v);
    $v = "$v";
    $v =~ s/[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]//g;
    $v = substr($v, 0, $max // 200);
    return $v;
}

sub _cs_num {
    my ($v) = @_;
    return (defined($v) && !ref($v) && $v =~ /^(\d{1,9})(?:\.\d+)?$/) ? int($1) : 0;
}

# Only plain https URLs without whitespace/quotes/angle brackets.
sub _cs_url {
    my ($v) = @_;
    $v = _cs_str($v, 500);
    return $v =~ m{^https://[^\s<>"'\\`|]+$} ? $v : '';
}

# Install command, built only from validated parts. Returns undef if anything is off.
sub _cs_command {
    my ($type, $slug) = @_;
    my $dir = $CS_TYPE_DIR{$type // ''} // return undef;
    return undef if !defined($slug) || $slug !~ $CS_SLUG_RE;
    return qq{bash -c "\$(curl -fsSL $CS_RAW/$dir/$slug.sh)"};
}

sub _cs_resources {
    my ($m) = @_;
    my $r = ref($m->{resources}) eq 'HASH' ? $m->{resources} : {};
    return { cpu => _cs_num($r->{cpu}), ram => _cs_num($r->{ram}), hdd => _cs_num($r->{hdd}), os => '', version => '' };
}

# Logo guess: selfh.st icon named after the script name (about 70% of the old catalog's logos
# followed this rule). The browser hides the image if it does not exist.
sub _cs_logo_guess {
    my ($name) = @_;
    my $n = lc(_cs_str($name, 100));
    $n =~ s/[^a-z0-9]+/-/g;
    $n =~ s/^-+|-+$//g;
    return $n =~ /^[a-z0-9][a-z0-9-]{0,99}$/ ? "$CS_LOGO/$n.webp" : '';
}

# One catalog entry (same shape for every source; the GUI shows what is set).
sub _cs_entry {
    my (%a) = @_;
    my $cmd = _cs_command($a{type}, $a{slug});
    return {
        slug => $a{slug}, name => $a{name}, description => '', type => $a{type},
        categories => [ $CS_TYPE_LABEL{ $a{type} } ], logo => $a{logo} // '', website => '', documentation => '',
        page => "$CS_SITE/$a{slug}", source_url => $a{source_url} // '', port => 0, updateable => 0, privileged => 0,
        default_user => '', default_passwd => '', execute_in => [], notes => [], resources => $a{resources} // _cs_resources({}),
        version => '', updated => '', disabled => $a{disabled} ? 1 : 0, disable_message => '', dev => 0,
        variants => $cmd ? [ { id => 'default', label => 'Default', command => $cmd, resources => $a{resources} // _cs_resources({}),
            config_path => '' } ] : [],
    };
}

# Categories = script types, in a fixed order, only those with scripts.
sub _cs_type_categories {
    my ($scripts) = @_;
    my %count;
    $count{ $_->{type} }++ for @$scripts;
    my $i = 0;
    return [ map { { name => $CS_TYPE_LABEL{$_}, icon => '', sort_order => $i++, count => $count{$_} } }
        grep { $count{$_} } qw(lxc vm addon pve turnkey) ];
}

# User-Agent "hotte-pve-tools/<version>" (version from the installed metadata.json if available)
sub _cs_user_agent {
    my $v = eval { decode_json(file_get_contents('/usr/share/hotte-pve-tools/metadata.json'))->{version} };
    return (defined($v) && !ref($v) && $v =~ /^([0-9][0-9A-Za-z.+~-]{0,20})$/) ? "hotte-pve-tools/$1" : 'hotte-pve-tools';
}

# GET <url> -> body. Retries on 429/5xx with a short back-off. Dies with a readable message
# ("HTTP 404 from ..." for a missing file).
sub _cs_http_get {
    my ($url, $max, $accept) = @_;
    require LWP::UserAgent;
    my $ua = LWP::UserAgent->new(
        timeout  => 30,
        agent    => _cs_user_agent(),
        max_size => $max // 32 * 1024 * 1024,
        ssl_opts => { verify_hostname => 1 },
    );
    $ua->default_header('Accept' => $accept // 'application/json');
    # same proxy as the plugin update check: Datacenter -> Options -> HTTP proxy
    my $proxy = eval { PVE::Cluster::cfs_read_file('datacenter.cfg')->{http_proxy} };
    $ua->proxy(['http', 'https'], $proxy) if $proxy;
    my $res;
    for my $try (1 .. 3) {
        $res = $ua->get($url);
        last if $res->is_success;
        my $code = $res->code;
        last if $try == 3 || ($code != 429 && $code < 500);
        my $wait = $res->header('Retry-After') // '';
        $wait = ($wait =~ /^(\d{1,2})$/) ? $1 : $try * 2;
        sleep($wait > 10 ? 10 : ($wait || 1));
    }
    die "HTTP " . $res->code . " from " . ($url =~ m{^(https?://[^/]+)} ? $1 : 'server') . "\n" if !$res->is_success;
    die "Response too large\n" if $res->header('Client-Aborted') || $res->header('X-Died');
    return $res->decoded_content // $res->content;
}

sub _cs_http_json {
    my ($url) = @_;
    my $data = eval { decode_json(_cs_http_get($url)) };
    die $@ if $@ && $@ =~ /^(?:HTTP |Response too large)/;
    die "Invalid JSON from server\n" if !defined($data) || ref($data) ne 'HASH';
    return $data;
}

# Catalog from the scripts index of community-scripts.org (dies on error).
sub _cs_fetch_index {
    my $d = _cs_http_json($CS_INDEX);
    die "Unexpected response from community-scripts.org (no scripts)\n" if ref($d->{scripts}) ne 'ARRAY';
    my (@scripts, %seen);
    my ($skipped, $deleted) = (0, 0);
    foreach my $r (@{ $d->{scripts} }) {
        if (ref($r) ne 'HASH') { $skipped++; next; }
        my $slug = _cs_str($r->{slug}, 100);
        my $type = _cs_str($r->{type}, 20);
        my $status = _cs_str($r->{status}, 20);
        if ($slug !~ $CS_SLUG_RE || !$CS_TYPE_DIR{$type} || $seen{"$type/$slug"}++) { $skipped++; next; }
        if ($status eq 'deleted') { $deleted++; next; }
        my $name = _cs_str($r->{name}, 100);
        $name = $slug if $name !~ /\S/;
        push @scripts, _cs_entry(slug => $slug, name => $name, type => $type, logo => _cs_logo_guess($name),
            resources => _cs_resources($r), disabled => $status eq 'disabled');
    }
    die "Catalog is empty\n" if !@scripts;
    @scripts = sort { lc($a->{name}) cmp lc($b->{name}) } @scripts;
    return {
        fetched => time(), source => $CS_INDEX, source_kind => 'index', project => 'https://community-scripts.org',
        license => 'MIT', total => scalar(@scripts), skipped => $skipped, deleted => $deleted,
        scripts => \@scripts, categories => _cs_type_categories(\@scripts),
    };
}

# Catalog from the file list of the GitHub repository (one API call): only what the file names tell.
sub _cs_fetch_github {
    my $d = _cs_http_json($CS_GH_TREE);
    die "Unexpected response from GitHub (no tree)\n" if ref($d->{tree}) ne 'ARRAY';
    my %dirs = (ct => 'lxc', vm => 'vm', turnkey => 'turnkey', 'tools/pve' => 'pve', 'tools/addon' => 'addon');
    my @scripts;
    foreach my $e (@{ $d->{tree} }) {
        next if ref($e) ne 'HASH' || ($e->{type} // '') ne 'blob';
        my $path = _cs_str($e->{path}, 200);
        my ($dir, $slug) = $path =~ m{^(ct|vm|turnkey|tools/pve|tools/addon)/([a-z0-9][a-z0-9._-]{0,99})\.sh$} or next;
        push @scripts, _cs_entry(slug => $slug, name => $slug, type => $dirs{$dir}, source_url => "$CS_GH_REPO/blob/main/$path");
    }
    die "No scripts found in the GitHub repository\n" if !@scripts;
    @scripts = sort { lc($a->{name}) cmp lc($b->{name}) } @scripts;
    return {
        fetched => time(), source => $CS_GH_REPO, source_kind => 'github', truncated => $d->{truncated} ? 1 : 0,
        project => 'https://community-scripts.org', license => 'MIT', total => scalar(@scripts), skipped => 0,
        scripts => \@scripts, categories => _cs_type_categories(\@scripts),
    };
}

# Details from the header of one script, e.g.
#   # Author: ...
#   # Source: https://docs.example.org/ | Github: https://github.com/x/y
#   APP="Name"
#   var_tags="${var_tags:-a;b}"   var_os / var_version / var_cpu / var_ram / var_disk / var_arm64 / var_unprivileged
# Only regexes over the first lines; the script is never run.
sub _cs_parse_header {
    my ($text) = @_;
    my $d = { app => '', author => '', website => '', github => '', tags => [], os => '', version => '',
        cpu => 0, ram => 0, disk => 0, arm64 => '', unprivileged => '', updatable => 0, web_scheme => '', web_port => 0,
        web_path => '' };
    my @lines = split(/\n/, substr($text // '', 0, 64 * 1024), 121);
    pop @lines if @lines > 120;
    foreach my $l (@lines) {
        $l =~ s/\r$//;
        if ($l =~ /^#\s*Author:\s*(.{1,200})$/) {
            ($d->{author} = _cs_str($1, 100)) =~ s/\s+$//;
        } elsif ($l =~ /^#\s*Source:\s*(.{1,600})$/) {
            foreach my $part (split(/\s*\|\s*/, $1)) {
                my ($label, $url) = $part =~ /^\s*(?:([A-Za-z]+):\s*)?(https:\/\/\S+)\s*$/ or next;
                $url = _cs_url($url) or next;
                if ((defined($label) && lc($label) eq 'github') || $url =~ m{^https://github\.com/}) {
                    $d->{github} ||= $url;
                } else {
                    $d->{website} ||= $url;
                }
            }
        } elsif ($l =~ /^APP="([^"\$`\\]{1,100})"\s*$/) {
            $d->{app} = _cs_str($1, 100);
        } elsif ($l =~ /^var_(tags|os|version|cpu|ram|disk|arm64|unprivileged)="\$\{var_\1:-([^}"\$`\\]{0,200})\}"\s*$/) {
            my ($k, $v) = ($1, $2);
            if ($k eq 'tags') {
                $d->{tags} = [ grep { /^[A-Za-z0-9][A-Za-z0-9 ._+-]{0,30}$/ } split(/;/, $v) ];
                splice(@{ $d->{tags} }, 10) if @{ $d->{tags} } > 10;
            } elsif ($k =~ /^(?:cpu|ram|disk)$/) {
                $d->{$k} = _cs_num($v);
            } elsif ($k eq 'arm64') {
                $d->{arm64} = $v eq 'yes' ? 1 : $v eq 'no' ? 0 : '';
            } elsif ($k eq 'unprivileged') {
                $d->{unprivileged} = $v eq '1' ? 1 : $v eq '0' ? 0 : '';
            } else {
                $d->{$k} = $v =~ /^([A-Za-z0-9._-]{1,40})$/ ? $1 : '';
            }
        }
    }
    $d->{updatable} = ($text // '') =~ /^\s*function\s+update_script\s*\(\)/m ? 1 : 0;
    # web interface from the closing lines, e.g.  echo -e "${GATEWAY}${BGN}http://${IP}:3000${CL}"
    if (($text // '') =~ m{^\s*echo\s+-e\s+"\$\{(?:GATEWAY|TAB)[^"\n]{0,80}?(https?)://\$\{IP\}(?::(\d{1,5}))?(/[A-Za-z0-9._~/-]{0,100})?\$\{CL\}"\s*$}m) {
        my ($scheme, $port, $path) = ($1, $2, $3 // '');
        $d->{web_scheme} = $scheme;
        $d->{web_port} = defined($port) && $port > 0 && $port < 65536 ? int($port) : 0;
        $d->{web_path} = $path;
    }
    return $d;
}

# Description of the upstream project from its GitHub repository (not text of community-scripts).
# '' if the link is not a plain github.com/<owner>/<repo> or GitHub does not answer.
sub _cs_github_description {
    my ($url) = @_;
    my ($owner, $repo) = ($url // '') =~ m{^https://github\.com/([A-Za-z0-9_.-]{1,100})/([A-Za-z0-9_.-]{1,100})/?(?:[#?].*)?$} or return '';
    $repo =~ s/\.git$//;
    return '' if $owner =~ /^\.+$/ || $repo =~ /^\.+$/ || $repo eq '';
    my $d = eval { _cs_http_json("https://api.github.com/repos/$owner/$repo") } or return '';
    my $desc = _cs_str($d->{description}, 400);
    $desc =~ s/^\s+|\s+$//g;
    return $desc;
}

sub _cs_cache_file { my ($src) = @_; return ($src // '') eq 'github' ? $CS_CACHE_GH : $CS_CACHE_IDX; }

sub _cs_read_json_file {
    my ($file) = @_;
    return undef if !-f $file;
    my $c = eval { decode_json(file_get_contents($file, 32 * 1024 * 1024)) };
    return ref($c) eq 'HASH' ? $c : undef;
}

sub _cs_read_cache {
    my ($src) = @_;
    my $c = _cs_read_json_file(_cs_cache_file($src));
    return ($c && ref($c->{scripts}) eq 'ARRAY' && $c->{fetched}) ? $c : undef;
}

# Atomic write (rename). $file is one of the constant paths above or below $CS_DETAILS with a validated name.
sub _cs_write_json_file {
    my ($file, $data) = @_;
    mkdir($CS_CACHE_DIR, 0755) if !-d $CS_CACHE_DIR;
    my $tmp = "$file.tmp.$$";
    open(my $fh, '>', $tmp) or die "Cannot write cache: $!\n";
    print $fh encode_json($data);
    close($fh) or die "Cannot write cache: $!\n";
    rename($tmp, $file) or do { unlink($tmp); die "Cannot write cache: $!\n"; };
}

__PACKAGE__->register_method({
    name      => 'community_scripts',
    path      => 'community-scripts',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # outbound HTTPS + cache file in /var/cache needs root
    description => 'Catalog of community-scripts/ProxmoxVE (scripts index of community-scripts.org or the GitHub file list, '
        . 'cached 24 h). Read-only: returns install commands, never runs them.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node  => get_standard_option('pve-node'),
            force => { type => 'boolean', optional => 1, description => 'Refresh the cache now (ignored if it is younger than 60 s).' },
            source => { type => 'string', enum => ['index', 'github', 'api'], optional => 1, default => 'index',
                description => 'index = scripts index of community-scripts.org (names, types, status, resources), '
                    . 'github = file list of the GitHub repository (names and commands only). '
                    . "'api' is an old name for 'index'." },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $src = ($param->{source} // 'index') eq 'github' ? 'github' : 'index';
        my $cache = _cs_read_cache($src);
        my $age = $cache ? time() - $cache->{fetched} : undef;
        my $fresh = $cache && $age >= 0 && $age < $CS_TTL;

        if ($fresh && !($param->{force} && $age >= $CS_MIN_FORCE)) {
            return { %$cache, cached => 1, stale => 0, source_kind => $src };
        }

        my $catalog = eval { $src eq 'github' ? _cs_fetch_github() : _cs_fetch_index() };
        if (my $err = $@) {
            $err =~ s/\s+$//;
            $err = substr($err, 0, 400);
            warn "homelab-tools: community-scripts: fetch failed: $err\n";
            return { %$cache, cached => 1, stale => 1, error => $err, source_kind => $src } if $cache;
            # no cache: an empty catalog with the reason, so the GUI can explain it and offer the other source
            return { scripts => [], categories => [], total => 0, fetched => 0, cached => 0, stale => 0,
                error => $err, source_kind => $src };
        }
        eval { _cs_write_json_file(_cs_cache_file($src), $catalog) };
        warn "homelab-tools: community-scripts: $@" if $@;
        # the full catalog of the closed API is not used any more
        unlink($CS_CACHE_OLD) if $src eq 'index' && -f $CS_CACHE_OLD;
        return { %$catalog, cached => 0, stale => 0, source_kind => $src };
    },
});

__PACKAGE__->register_method({
    name      => 'community_scripts_details',
    path      => 'community-scripts-details',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # outbound HTTPS + cache file in /var/cache needs root
    description => 'Details of one community script, read from the header of the script file on GitHub '
        . '(website, upstream repository, tags, OS, web interface port, ...) plus the description of the upstream '
        . 'project from its GitHub repository. Cached 7 days. The script is never run.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            type => { type => 'string', enum => [ sort keys %CS_TYPE_DIR ] },
            slug => { type => 'string', pattern => '[a-z0-9][a-z0-9._-]{0,99}' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my ($type, $slug) = ($param->{type}, $param->{slug});
        ($slug) = $slug =~ /^([a-z0-9][a-z0-9._-]{0,99})$/ or die "invalid slug\n";
        ($type) = $type =~ /^(lxc|vm|pve|addon|turnkey)$/ or die "invalid type\n";
        die "invalid slug\n" if $slug =~ /\.\./;
        my $file = "$CS_DETAILS/$type-$slug.json";
        my $c = _cs_read_json_file($file);
        my $age = $c && $c->{fetched} ? time() - $c->{fetched} : undef;
        return { %$c, cached => 1 } if defined($age) && $age >= 0 && $age < $CS_DETAILS_TTL && ($c->{v} // 0) >= 2;

        my $url = "$CS_RAW/$CS_TYPE_DIR{$type}/$slug.sh";
        my $text = eval { _cs_http_get($url, 1024 * 1024, 'text/plain') };
        if (my $err = $@) {
            $err =~ s/\s+$//;
            $err = substr($err, 0, 300);
            return { %$c, cached => 1, stale => 1, error => $err } if $c && $err !~ /^HTTP 404 /;
            # 404: listed upstream, but there is no script file (yet)
            return { slug => $slug, type => $type, fetched => 0, found => 0, error => ($err =~ /^HTTP 404 / ? '' : $err) };
        }
        my $d = { %{ _cs_parse_header($text) }, slug => $slug, type => $type, fetched => time(), found => 1, v => 2,
            script_url => "$CS_GH_REPO/blob/main/$CS_TYPE_DIR{$type}/$slug.sh" };
        $d->{github_description} = _cs_github_description($d->{github});
        eval {
            mkdir($CS_DETAILS, 0755) if !-d $CS_DETAILS;
            _cs_write_json_file($file, $d);
        };
        warn "homelab-tools: community-scripts-details: $@" if $@;
        return { %$d, cached => 0 };
    },
});

# ################################################################
# MODULE: Login Protection (fail2ban)
# Bans addresses after repeated failed logins to the Proxmox VE GUI/API (pvedaemon journal) and,
# optionally, to SSH. Node-local: fail2ban reads the local journal and bans in the local nftables.
#   /etc/pve/homelab-tools/login-protection/<node>.json   settings
#   /etc/fail2ban/filter.d/hotte-pve.conf                 filter (generated)
#   /etc/fail2ban/jail.d/zz-hotte-pve-tools.conf          jails (generated, read after Debian's defaults)
# ################################################################

my $LP_CONFIG_DIR = "$PROXY_CONFIG_DIR/login-protection";
my $LP_FILTER_FILE = '/etc/fail2ban/filter.d/hotte-pve.conf';
my $LP_JAIL_FILE = '/etc/fail2ban/jail.d/zz-hotte-pve-tools.conf';
my $LP_JAIL = 'hotte-pve';
my $LP_CLIENT = '/usr/bin/fail2ban-client';
# never banned when 'ignore_private' is on: RFC 1918, CGNAT/Tailscale, ULA, link-local
my @LP_PRIVATE = qw(10.0.0.0/8 172.16.0.0/12 192.168.0.0/16 100.64.0.0/10 fc00::/7 fe80::/10);

my $LP_DEFAULTS = {
    enabled => 1, ssh => 1, maxretry => 5, findtime => 10, bantime => 60, increment => 1,
    ignore_mine => 1, ignore_private => 1, ignore => [], all_ports => 0, forwards => 0,
};

my $LP_PARAMS = {
    enabled => { type => 'boolean', optional => 1, description => 'Protect the Proxmox VE login (port 8006).' },
    ssh => { type => 'boolean', optional => 1, description => 'Protect SSH (jail sshd).' },
    maxretry => { type => 'integer', minimum => 3, maximum => 20, optional => 1,
        description => 'Failed logins until a ban.' },
    findtime => { type => 'integer', minimum => 1, maximum => 1440, optional => 1,
        description => 'Time window for the failed logins, minutes.' },
    bantime => { type => 'integer', minimum => 1, maximum => 10080, optional => 1,
        description => 'Ban duration, minutes.' },
    increment => { type => 'boolean', optional => 1,
        description => 'Repeat offenders are banned longer (doubling, at most 1 week).' },
    ignore_mine => { type => 'boolean', optional => 1, description => "Never ban the stored 'my addresses'." },
    ignore_private => { type => 'boolean', optional => 1,
        description => 'Never ban private networks (10/8, 172.16/12, 192.168/16, 100.64/10, fc00::/7, fe80::/10).' },
    ignore => { type => 'string', maxLength => 4096, optional => 1,
        description => 'More addresses/networks that are never banned, comma or space separated.' },
    all_ports => { type => 'boolean', optional => 1,
        description => 'A ban blocks every port of the host (tcp and udp), not only the protected one.' },
    forwards => { type => 'boolean', optional => 1,
        description => 'A ban also blocks forwarded traffic of the address (port forwards to guests, routed traffic).' },
};

sub _lp_config_file { my ($node) = @_; return "$LP_CONFIG_DIR/$node.json"; }

# Stored settings over the defaults. Every value is checked again (the file is written into the
# fail2ban configuration: no newline or other text may get through).
sub _lp_get_config {
    my ($node) = @_;
    my $file = _lp_config_file($node);
    my $raw = -f $file ? eval { decode_json(file_get_contents($file)) } : undef;
    $raw = {} if ref($raw) ne 'HASH';
    my $cfg = { %$LP_DEFAULTS };
    foreach my $k (qw(enabled ssh increment ignore_mine ignore_private all_ports forwards)) {
        $cfg->{$k} = $raw->{$k} ? 1 : 0 if exists($raw->{$k});
    }
    foreach my $k (qw(maxretry findtime bantime)) {
        my $p = $LP_PARAMS->{$k};
        next if !defined($raw->{$k}) || "$raw->{$k}" !~ /^([0-9]{1,5})$/;
        my $n = int($1);
        $cfg->{$k} = $n if $n >= $p->{minimum} && $n <= $p->{maximum};
    }
    if (ref($raw->{ignore}) eq 'ARRAY') {
        my $list = eval { _proxy_parse_allow(join(' ', grep { defined && !ref } @{ $raw->{ignore} })) } // [];
        $cfg->{ignore} = [ grep { !_lp_too_broad($_) } @$list ];
    }
    $cfg->{configured} = -f $file ? 1 : 0;
    return $cfg;
}

# Settings from API parameters over the stored ones.
sub _lp_merge_params {
    my ($node, $param) = @_;
    my $cfg = _lp_get_config($node);
    delete $cfg->{configured};
    foreach my $k (qw(enabled ssh increment ignore_mine ignore_private all_ports forwards)) {
        $cfg->{$k} = $param->{$k} ? 1 : 0 if defined($param->{$k});
    }
    foreach my $k (qw(maxretry findtime bantime)) {
        $cfg->{$k} = int($param->{$k}) if defined($param->{$k});
    }
    if (defined($param->{ignore})) {
        $cfg->{ignore} = _proxy_parse_allow($param->{ignore});
        foreach my $n (@{ $cfg->{ignore} }) {
            die "'$n' is too broad for 'never ban' (at least /8 for IPv4, /16 for IPv6).\n" if _lp_too_broad($n);
        }
    }
    return $cfg;
}

# A never-ban entry must not switch the protection off for large parts of the internet.
sub _lp_too_broad {
    my ($net) = @_;
    my ($ip, $len) = split('/', $net, 2);
    return 0 if !defined($len);
    return $len < ($ip =~ /:/ ? 16 : 8) ? 1 : 0;
}

# apply + save of this node serialised (API calls, install task, 'my addresses' hook)
my $LP_LOCK = '/run/lock/hotte-pve-tools-login.lck';
sub _lp_locked {
    my ($code) = @_;
    my $res = PVE::Tools::lock_file($LP_LOCK, 60, $code);
    die $@ if $@;
    return $res;
}

# Addresses of the NPMplus CT on this node: the GUI behind the reverse proxy sees the CT as client,
# banning it would block the proxy route for everybody.
sub _lp_proxy_ips {
    my ($node) = @_;
    my $vmlist = (PVE::Cluster::get_vmlist() // {})->{ids} // {};
    my (@ips, %seen);
    # every NPMplus instance (cluster-wide and per node) whose CT runs here
    foreach my $inst (@{ _proxy_instances() }) {
        my $vm = $vmlist->{ $inst->{ctid} };
        next if !$vm || ($vm->{node} // '') ne $node;
        my $ips = eval { _proxy_ct_ips($inst->{ctid}, [], $inst->{cfg}) } // {};
        push @ips, grep { $_ ne '' && !$seen{$_}++ } map { $ips->{$_} // '' } qw(private_ip lan_ip);
    }
    return \@ips;
}

# Addresses of the cluster nodes: a wrong ban (all ports, forwards) must never cut the cluster traffic.
sub _lp_cluster_ips {
    my $members = eval { PVE::Cluster::get_members() } // {};
    return [] if ref($members) ne 'HASH';
    return [ grep { defined && m!^[0-9A-Fa-f:.]+\z! } map { ref($_) eq 'HASH' ? $_->{ip} : undef } values %$members ];
}

# Effective ignore list (without the always-present loopback).
sub _lp_ignore_list {
    my ($node, $cfg) = @_;
    my @list;
    push @list, @LP_PRIVATE if $cfg->{ignore_private};
    push @list, @{ _my_addresses() } if $cfg->{ignore_mine};
    push @list, @{ $cfg->{ignore} // [] };
    push @list, @{ _lp_proxy_ips($node) };
    push @list, @{ _lp_cluster_ips() };
    my %seen;
    # only plain addresses/networks end up in the file
    return [ grep { m!^[0-9A-Fa-f:.]+(?:/[0-9]{1,3})?\z! && !$seen{lc($_)}++ } @list ];
}

sub _lp_filter_text {
    return <<'EOF';
# Managed by Hotte Lab Tools for Proxmox VE - this file is overwritten.
# Failed logins to the Proxmox VE GUI/API as logged by pvedaemon, e.g.
#   pvedaemon[1234]: authentication failure; rhost=::ffff:203.0.113.7 user=root@pam msg=...
# Anchored at the start of the message and nothing after the address: user names and other logged
# text are attacker-controlled and must never be able to supply the address to ban. <ADDR> = no DNS.
# Only the first rhost= after the pvedaemon prefix can match. \s* = log files (journal: hostname prefix).
[Definition]
failregex = ^\s*(?:\S+ )?pvedaemon\[\d+\]: authentication failure; rhost=(?:::ffff:)?<ADDR> user=
ignoreregex =
journalmatch = _SYSTEMD_UNIT=pvedaemon.service
EOF
}

sub _lp_jail_text {
    my ($node, $cfg) = @_;
    my ($maxretry, $findtime, $bantime) = map { int($cfg->{$_}) } qw(maxretry findtime bantime);
    my $ignore = join(' ', '127.0.0.1/8', '::1', @{ _lp_ignore_list($node, $cfg) });
    my $common = "maxretry = $maxretry\nfindtime = ${findtime}m\nbantime = ${bantime}m\n";
    $common .= "bantime.increment = true\nbantime.maxtime = 1w\n" if $cfg->{increment};
    my $pve = $cfg->{enabled} ? 'true' : 'false';
    my $ssh = $cfg->{ssh} ? 'true' : 'false';
    # Ban actions (fail2ban's nftables action, inet table f2b-table). Default: only the jail's port.
    # all_ports: every tcp/udp port of the host. forwards: a second set in its own chain on the forward
    # hook (after DNAT, the source is still the attacker) for port forwards and routed traffic.
    my $action = '';
    if ($cfg->{all_ports} || $cfg->{forwards}) {
        # actname: one name per variant - fail2ban keeps one action per name and 'reload' does not
        # restart an action whose name stays, so a changed variant must change the name.
        my @a = $cfg->{all_ports}
            ? ('nftables[actname=hotte-allports, type=allports, name=%(__name__)s, protocol="tcp,udp"]')
            : ('nftables[actname=hotte-port, type=multiport, name=%(__name__)s, port="%(port)s", '
                . 'protocol="%(protocol)s"]');
        push @a, 'nftables[actname=hotte-forward, type=allports, name=%(__name__)s-fwd, protocol="tcp,udp", '
            . 'chain=f2b-forward, chain_hook=forward]' if $cfg->{forwards};
        $action = 'action = ' . join("\n         ", @a) . "\n";
    }
    return <<"EOF";
# Managed by Hotte Lab Tools for Proxmox VE - this file is overwritten.
# Change the settings in the GUI: node -> Hotte Lab Tools -> Login Protection.
# ignoreip only for these two jails (other jails keep their own settings).

[$LP_JAIL]
enabled = $pve
backend = systemd
filter = $LP_JAIL
port = 8006
usedns = no
ignoreip = $ignore
${action}${common}
[sshd]
enabled = $ssh
backend = systemd
# OpenSSH >= 9.8 logs failed logins from sshd-session; Debian's defaults-debian.conf finds them only
# through the unit ssh.service (this is the default of Debian's filter.d/sshd.conf).
journalmatch = _SYSTEMD_UNIT=ssh.service + _COMM=sshd + _COMM=sshd-session
ignoreip = $ignore
${action}${common}
EOF
}

sub _lp_run {
    my ($cmd, $timeout) = @_;
    my $out = '';
    run_command($cmd, outfunc => sub { $out .= "$_[0]\n"; }, errfunc => sub { $out .= "$_[0]\n"; },
        timeout => $timeout // 30);
    return $out;
}

# Write the generated files, test them with fail2ban-client, then (re)start fail2ban. On a failed
# test the previous files are restored.
sub _lp_apply {
    my ($node, $cfg) = @_;
    die "fail2ban is not installed.\n" if !-x $LP_CLIENT;
    my %old;
    foreach my $f ($LP_FILTER_FILE, $LP_JAIL_FILE) {
        $old{$f} = -f $f ? file_get_contents($f) : undef;
    }
    PVE::Tools::file_set_contents($LP_FILTER_FILE, _lp_filter_text());
    my $jail = _lp_jail_text($node, $cfg);
    PVE::Tools::file_set_contents($LP_JAIL_FILE, $jail);
    eval { _lp_run([$LP_CLIENT, '--test'], 60) };
    if (my $err = $@) {
        foreach my $f (keys %old) {
            if (defined($old{$f})) {
                PVE::Tools::file_set_contents($f, $old{$f});
            } else {
                unlink($f);
            }
        }
        die "fail2ban rejected the configuration, nothing changed: $err";
    }
    my $active = '';
    run_command(['systemctl', 'is-active', 'fail2ban.service'], outfunc => sub { $active = $_[0]; },
        errfunc => sub {}, noerr => 1, timeout => 10);
    # fail2ban 1.1 'reload' drops removed actions but does not start changed ones (the jail ends up
    # without a working action): a changed ban scope needs a restart (bans are restored from its db).
    my $actions = sub { join("\n", grep { /^action = |^\s+nftables\[/ } split(/\n/, $_[0] // '')) };
    my $changed = $actions->($old{$LP_JAIL_FILE}) ne $actions->($jail);
    if ($active eq 'active' && !$changed) {
        _lp_run([$LP_CLIENT, 'reload'], 60);
    } elsif ($active eq 'active') {
        _lp_run(['systemctl', 'restart', 'fail2ban.service'], 90);
    } else {
        _lp_run(['systemctl', 'enable', '--now', 'fail2ban.service'], 60);
    }
}

sub _lp_save_config {
    my ($node, $cfg) = @_;
    my %save = map { $_ => $cfg->{$_} } keys %$LP_DEFAULTS;
    PVE::Cluster::cfs_lock_domain($PROXY_LOCK_DOMAIN, 10, sub {
        File::Path::make_path($LP_CONFIG_DIR) if !-d $LP_CONFIG_DIR;
        PVE::Tools::file_set_contents(_lp_config_file($node), JSON->new->canonical->pretty->encode(\%save));
    });
    die $@ if $@;
}

# 'fail2ban-client status <jail>' -> counters and banned addresses
sub _lp_jail_status {
    my ($jail) = @_;
    my $out = eval { _lp_run([$LP_CLIENT, 'status', $jail], 15) };
    return { name => $jail, active => 0 } if $@;
    my $st = { name => $jail, active => 1, banned => [] };
    my %map = ('Currently failed' => 'currently_failed', 'Total failed' => 'total_failed',
        'Currently banned' => 'currently_banned', 'Total banned' => 'total_banned');
    foreach my $line (split(/\n/, $out)) {
        if ($line =~ /(Currently failed|Total failed|Currently banned|Total banned):\s*(\d+)/) {
            $st->{ $map{$1} } = int($2);
        } elsif ($line =~ /Banned IP list:\s*(.*)$/) {
            $st->{banned} = [ grep { /^[0-9A-Fa-f:.]+$/ } split(/\s+/, $1) ];
        }
    }
    # ban end times (fail2ban >= 0.11): "<ip> \t<start> + <secs> = <end>"
    my %until;
    my $times = eval { _lp_run([$LP_CLIENT, 'get', $jail, 'banip', '--with-time'], 15) } // '';
    foreach my $line (split(/\n/, $times)) {
        $until{$1} = $2 if $line =~ /^([0-9A-Fa-f:.]+)\s.*=\s*(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\s*$/;
    }
    $st->{banned} = [ map { { ip => $_, until => $until{$_} // '' } } @{ $st->{banned} } ];
    return $st;
}

# Failed GUI/API logins of the last 24 hours from the journal, grouped by address.
sub _lp_recent_failures {
    my %by;
    my $out = '';
    eval {
        run_command(['journalctl', '-u', 'pvedaemon.service', '--since', '-24h', '--no-pager', '-o', 'short-iso',
                '-n', '5000', '--grep', 'authentication failure; rhost='],
            outfunc => sub { $out .= "$_[0]\n"; }, errfunc => sub {}, noerr => 1, timeout => 20);
    };
    foreach my $line (split(/\n/, $out)) {
        next if $line !~ /^(\S+)\s+\S+\s+pvedaemon\[\d+\]: authentication failure; rhost=(\S+) user=(\S*)/;
        my ($ts, $ip, $user) = ($1, _ip_normalize($2), $3);
        my $e = $by{$ip} //= { ip => $ip, count => 0, users => {} };
        $e->{count}++;
        # journalctl --grep does not always print in time order
        $ts =~ s/^(\d{4}-\d\d-\d\d)T(\d\d:\d\d:\d\d).*$/$1 $2/;
        $e->{last} = $ts if !defined($e->{last}) || $ts gt $e->{last};
        $e->{users}->{$user} = 1 if $user ne '' && keys(%{ $e->{users} }) < 5;
    }
    my @list = sort { $b->{count} <=> $a->{count} } values %by;
    $_->{users} = join(', ', sort keys %{ $_->{users} }) for @list;
    return [ @list[0 .. ($#list < 49 ? $#list : 49)] ];
}

__PACKAGE__->register_method({
    name      => 'login_protection_status',
    path      => 'login-protection',
    method    => 'GET',
    protected => 1,
    proxyto   => 'node',
    description => 'Login protection (fail2ban): installed/running, settings, banned addresses, failed logins of the last 24 hours.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Audit']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            client => { type => 'string', maxLength => 64, optional => 1,
                description => 'Address of the browser as seen by the node the GUI is connected to (from GET '
                    . 'my-addresses). Only used for the lockout warning: with proxyto this node would see the '
                    . 'address of the forwarding node instead.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $node = $param->{node};
        my $rpcenv = PVE::RPCEnvironment::get();
        my $res = { installed => (-x $LP_CLIENT ? 1 : 0), running => 0, version => '', jails => [] };
        my $cfg = _lp_get_config($node);
        $res->{config} = $cfg;
        $res->{managed} = -f $LP_JAIL_FILE ? 1 : 0;
        # 'client' = the browser address as the GUI's own node saw it (with proxyto this node only sees
        # the forwarding node); anything but exactly one address falls back to the caller.
        my $client = '';
        if (defined($param->{client}) && $param->{client} ne '') {
            my $l = eval { _proxy_parse_allow($param->{client}) } // [];
            $client = $l->[0] if @$l == 1 && $l->[0] !~ m!/!;
        }
        $client = _ip_normalize(eval { $rpcenv->get_client_ip() }) // '' if $client eq '';
        $res->{client_ip} = "$client";
        if ($res->{installed}) {
            run_command(['dpkg-query', '-W', '-f', '${Version}', 'fail2ban'],
                outfunc => sub { $res->{version} = $_[0]; }, errfunc => sub {}, noerr => 1, timeout => 10);
            my $active = '';
            run_command(['systemctl', 'is-active', 'fail2ban.service'], outfunc => sub { $active = $_[0]; },
                errfunc => sub {}, noerr => 1, timeout => 10);
            $res->{running} = $active eq 'active' ? 1 : 0;
            if ($res->{running}) {
                my $out = eval { _lp_run([$LP_CLIENT, 'status'], 15) } // '';
                my ($list) = $out =~ /Jail list:\s*(.*)$/m;
                my @jails = grep { /^[A-Za-z0-9_.-]+$/ } split(/[\s,]+/, $list // '');
                $res->{jails} = [ map { _lp_jail_status($_) } @jails ];
            }
        }
        if ($client ne '') {
            my @ign = ('127.0.0.1/8', '::1', @{ _lp_ignore_list($node, $cfg) });
            $res->{client_ignored} = (grep { _ip_in_cidr($client, $_) } @ign) ? 1 : 0;
        }
        # user names of failed logins (often mistyped passwords) and their addresses: like the
        # system log only with Sys.Syslog
        my $authuser = $rpcenv->get_user();
        if ($rpcenv->check($authuser, "/nodes/$node", ['Sys.Syslog'], 1)) {
            $res->{recent_failures} = _lp_recent_failures();
        } else {
            $res->{recent_failures} = [];
            $res->{recent_failures_hidden} = 1;
        }
        return $res;
    },
});

__PACKAGE__->register_method({
    name      => 'login_protection_set',
    path      => 'login-protection',
    method    => 'POST',
    protected => 1,
    proxyto   => 'node',
    description => 'Save the login protection settings of this node and apply them to fail2ban.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            %$LP_PARAMS,
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $node = $param->{node};
        die "fail2ban is not installed - install it first.\n" if !-x $LP_CLIENT;
        _lp_locked(sub {
            my $cfg = _lp_merge_params($node, $param);
            _lp_apply($node, $cfg);
            _lp_save_config($node, $cfg);
        });
        return { success => 1, message => 'Login protection applied on node ' . $node . '.' };
    },
});

__PACKAGE__->register_method({
    name      => 'login_protection_install',
    path      => 'login-protection-install',
    method    => 'POST',
    protected => 1,
    proxyto   => 'node',
    description => 'Install fail2ban from the Debian repositories and apply the given settings (worker task).',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            %$LP_PARAMS,
        },
    },
    returns => { type => 'string' },
    code => sub {
        my ($param) = @_;
        my $rpcenv = PVE::RPCEnvironment::get();
        my $authuser = $rpcenv->get_user();
        my $node = $param->{node};
        my $cfg = _lp_merge_params($node, $param);

        my $worker = sub {
            my $print = sub { print "$_[0]\n"; };
            if (-x $LP_CLIENT) {
                print "fail2ban is already installed.\n";
            } else {
                local $ENV{DEBIAN_FRONTEND} = 'noninteractive';
                my $install = sub {
                    run_command(['apt-get', 'install', '-y', '--no-install-recommends', 'fail2ban'],
                        outfunc => $print, errfunc => $print, timeout => 600);
                };
                eval { $install->() };
                if ($@) {
                    # stale package lists: refresh once (errors of single repositories, e.g. the
                    # enterprise repository without subscription, do not stop the retry)
                    print "\nInstallation failed, refreshing the package lists (apt-get update) and retrying ...\n";
                    run_command(['apt-get', 'update'], outfunc => $print, errfunc => $print, noerr => 1, timeout => 600);
                    $install->();
                }
            }
            print "\nApplying the settings (filter $LP_FILTER_FILE, jails $LP_JAIL_FILE) ...\n";
            _lp_locked(sub {
                _lp_apply($node, $cfg);
                _lp_save_config($node, $cfg);
            });
            print "Login protection is active on node '$node'.\n";
            print "Cluster: fail2ban works per node - install it on every node that is reachable from outside.\n";
        };
        return $rpcenv->fork_worker('homelabfail2ban', $node, $authuser, $worker);
    },
});

__PACKAGE__->register_method({
    name      => 'login_protection_unban',
    path      => 'login-protection-unban',
    method    => 'POST',
    protected => 1,
    proxyto   => 'node',
    description => 'Lift a ban (one address in one jail or in all jails) or all bans.',
    permissions => {
        check => ['perm', '/nodes/{node}', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            ip => { type => 'string', maxLength => 64, optional => 1,
                description => 'Address to unban. Without: all bans of all jails.' },
            jail => { type => 'string', pattern => '[A-Za-z0-9_.-]{1,64}', optional => 1,
                description => 'Jail (default: all).' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        die "fail2ban is not installed.\n" if !-x $LP_CLIENT;
        my $ip = $param->{ip} // '';
        if ($ip eq '') {
            _lp_run([$LP_CLIENT, 'unban', '--all'], 30);
            return { success => 1, message => 'All bans lifted.' };
        }
        my $list = _proxy_parse_allow($ip);
        die "Give exactly one address.\n" if @$list != 1 || $list->[0] =~ m!/!;
        ($ip) = $list->[0] =~ /^([0-9A-Fa-f:.]+)$/;
        if (my $jail = $param->{jail}) {
            _lp_run([$LP_CLIENT, 'set', $jail, 'unbanip', $ip], 30);
        } else {
            _lp_run([$LP_CLIENT, 'unban', $ip], 30);
        }
        return { success => 1, message => "Ban of $ip lifted." };
    },
});

# ################################################################
# MODULE: My Addresses
# Fixed public addresses of the admin, stored once (cluster-wide) and offered in the source
# restriction of port forwards and in the access protection, so they need not be typed again.
# ################################################################

my $MY_ADDR_FILE = "$PROXY_CONFIG_DIR/my-addresses.json";

sub _my_addresses {
    return [] if !-f $MY_ADDR_FILE;
    my $cfg = eval { decode_json(file_get_contents($MY_ADDR_FILE)) };
    my $list = ref($cfg) eq 'HASH' && ref($cfg->{addresses}) eq 'ARRAY' ? $cfg->{addresses} : [];
    # re-check what comes from the file; invalid entries are dropped
    return eval { _proxy_parse_allow(join(' ', grep { defined && !ref } @$list)) } // [];
}

__PACKAGE__->register_method({
    name      => 'my_addresses',
    path      => 'my-addresses',
    method    => 'GET',
    protected => 1,
    description => 'Stored fixed public addresses of the admin and the address this request comes from.',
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
        my $client = _ip_normalize(eval { PVE::RPCEnvironment::get()->get_client_ip() }) // '';
        return { addresses => _my_addresses(), client_ip => "$client" };
    },
});

__PACKAGE__->register_method({
    name      => 'my_addresses_set',
    path      => 'my-addresses',
    method    => 'POST',
    protected => 1,
    description => 'Store the fixed public addresses of the admin (IPv4/IPv6, optional /prefix, max. 32). Empty clears them.',
    permissions => {
        check => ['perm', '/', ['Sys.Modify']],
    },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            addresses => { type => 'string', maxLength => 4096, optional => 1, default => '',
                description => 'Addresses or networks, comma or space separated.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $list = _proxy_parse_allow($param->{addresses} // '');
        PVE::Cluster::cfs_lock_domain($PROXY_LOCK_DOMAIN, 10, sub {
            mkdir($PROXY_CONFIG_DIR, 0755) if !-d $PROXY_CONFIG_DIR;
            PVE::Tools::file_set_contents($MY_ADDR_FILE,
                JSON->new->canonical->pretty->encode({ addresses => $list }));
        });
        die $@ if $@;
        # The login protection uses them as never-banned addresses: re-apply it on every node whose
        # settings say so (the addresses are cluster-wide, the fail2ban files are per node).
        my $local = PVE::INotify::nodename();
        my (@done, @failed);
        foreach my $n (@{ PVE::Cluster::get_nodelist() // [$local] }) {
            my ($node) = "$n" =~ /^([A-Za-z0-9][A-Za-z0-9.-]{0,62})$/ or next;
            next if !-f _lp_config_file($node) || !_lp_get_config($node)->{ignore_mine};
            eval {
                if ($node eq $local) {
                    _lp_locked(sub { _lp_apply($node, _lp_get_config($node)) }) if -x $LP_CLIENT;
                } else {
                    run_command(['pvesh', 'create', "/nodes/$node/homelab-tools/login-protection"],
                        outfunc => sub {}, errfunc => sub {}, timeout => 90);
                }
            };
            if (my $err = $@) {
                warn "homelab-tools: login protection on $node not updated: $err";
                push @failed, $node;
            } else {
                push @done, $node;
            }
        }
        my $msg = @$list ? 'Saved: ' . join(', ', @$list) . '.' : 'Stored addresses removed.';
        $msg .= ' Login protection updated on: ' . join(', ', @done) . '.' if @done;
        $msg .= ' Login protection NOT updated on: ' . join(', ', @failed)
            . ' - save its settings there again.' if @failed;
        return { success => 1, addresses => $list, message => $msg };
    },
});

# ################################################################
# MODULE: Scheduled Tasks (cron)
# Overview of everything cron runs on this node (/etc/crontab, /etc/cron.d, cron.hourly/daily/...,
# user crontabs) and of the systemd timers. Only the crontab of root can be changed here, and only by
# root@pam (a cron command runs as root). Files of packages and of PVE are read-only.
# Every change: digest check, 'crontab -n' syntax check, backup of the old crontab.
# ################################################################

my $CRON_SPOOL = '/var/spool/cron/crontabs';
my $CRON_LOCK = '/run/lock/hotte-pve-tools-cron.lck';
my $CRON_BACKUP_DIR = '/var/lib/pve-homelab-tools/cron-backup';
my $CRON_BACKUP_KEEP = 20;
my $CRON_OFF = '#disabled#'; # marker of a job switched off in the GUI
my %CRON_SHORT = map { $_ => 1 } qw(@reboot @yearly @annually @monthly @weekly @daily @midnight @hourly);
my %CRON_SHORT_FIELDS = ('@yearly' => '0 0 1 1 *', '@annually' => '0 0 1 1 *', '@monthly' => '0 0 1 * *',
    '@weekly' => '0 0 * * 0', '@daily' => '0 0 * * *', '@midnight' => '0 0 * * *', '@hourly' => '0 * * * *');

# One field -> { value => 1 }; undef if invalid.
sub _cron_field {
    my ($text, $min, $max, $names) = @_;
    my %set;
    foreach my $part (split(/,/, $text, -1)) {
        my ($range, $step) = $part =~ m{^([^/]+)(?:/([0-9]{1,3}))?$} or return undef;
        my ($from, $to);
        if ($range eq '*') {
            ($from, $to) = ($min, $max);
        } else {
            my ($a, $b) = lc($range) =~ /^([a-z0-9]+)(?:-([a-z0-9]+))?$/ or return undef;
            return undef if defined($step) && !defined($b);
            $b //= $a;
            foreach ($a, $b) {
                $_ = $names->{$_} if $names && exists($names->{$_});
                return undef if !/^[0-9]{1,2}$/;
            }
            ($from, $to) = (int($a), int($b));
        }
        $step //= 1;
        return undef if $step < 1 || $from < $min || $to > $max || $from > $to;
        for (my $i = $from; $i <= $to; $i += $step) { $set{$i} = 1; }
    }
    return %set ? \%set : undef;
}

# Parsed schedule; undef if invalid. '@reboot' has no fields.
sub _cron_schedule {
    my ($text) = @_;
    return { reboot => 1 } if $text eq '@reboot';
    $text = $CRON_SHORT_FIELDS{$text} // $text;
    my @f = split(/\s+/, $text);
    return undef if @f != 5;
    my ($i, $j) = (1, 0);
    my %mon = map { $_ => $i++ } qw(jan feb mar apr may jun jul aug sep oct nov dec);
    my %dow = map { $_ => $j++ } qw(sun mon tue wed thu fri sat);
    my $s = { min => _cron_field($f[0], 0, 59), hour => _cron_field($f[1], 0, 23), dom => _cron_field($f[2], 1, 31),
        mon => _cron_field($f[3], 1, 12, \%mon), dow => _cron_field($f[4], 0, 7, \%dow) };
    return undef if grep { !$s->{$_} } qw(min hour dom mon dow);
    $s->{dow}->{0} = 1 if $s->{dow}->{7};
    # cron: if both day fields are restricted, one match is enough
    $s->{any_day} = ($f[2] !~ /^\*/ && $f[4] !~ /^\*/) ? 1 : 0;
    return $s;
}

# The next $count run times (epoch) after $now, local time.
sub _cron_next {
    my ($text, $count, $now) = @_;
    my $s = _cron_schedule($text);
    return [] if !$s || $s->{reboot};
    $now //= time();
    my @t = localtime($now);
    my @hours = sort { $a <=> $b } keys %{ $s->{hour} };
    my @mins = sort { $a <=> $b } keys %{ $s->{min} };
    my @out;
    for my $d (0 .. 3000) { # Feb 29 is at most 8 years away
        my $noon = POSIX::mktime(0, 0, 12, $t[3] + $d, $t[4], $t[5], 0, 0, -1) // last;
        my @day = localtime($noon);
        next if !$s->{mon}->{ $day[4] + 1 };
        my ($dom, $dow) = ($s->{dom}->{ $day[3] }, $s->{dow}->{ $day[6] });
        next if !($s->{any_day} ? ($dom || $dow) : ($dom && $dow));
        foreach my $h (@hours) {
            foreach my $m (@mins) {
                my $e = POSIX::mktime(0, $m, $h, $day[3], $day[4], $day[5], 0, 0, -1) // next;
                next if $e <= $now || (localtime($e))[2] != $h; # past, or skipped by daylight saving
                push @out, $e;
                return \@out if @out >= $count;
            }
        }
    }
    return \@out;
}

# One line -> { schedule, user, command } or undef (comment, variable, empty, not understood)
sub _cron_parse_line {
    my ($line, $has_user) = @_;
    return undef if $line =~ /^\s*(?:#|$)/ || $line =~ /^\s*["']?[A-Za-z_][A-Za-z0-9_]*["']?\s*=/;
    my ($sched, $rest) = $line =~ /^\s*(\@[a-z]+|\S+\s+\S+\s+\S+\s+\S+\s+\S+)\s+(\S.*?)\s*$/ or return undef;
    $sched =~ s/\s+/ /g;
    return undef if $sched =~ /^\@/ && !$CRON_SHORT{$sched};
    my $user = '';
    if ($has_user) {
        ($user, $rest) = $rest =~ /^(\S+)\s+(\S.*)$/ or return undef;
    }
    return { schedule => $sched, user => $user, command => $rest };
}

# Things to look at before a job runs unattended as root.
sub _cron_hints {
    my ($sched, $cmd) = @_;
    my @h;
    my $c = $cmd;
    push @h, { level => 'error', text => 'The command can delete data or guests (rm -r, mkfs, dd, wipefs, destroy ...). Check paths and names twice.' }
        if $c =~ m{\brm\s+(?:\S+\s+)*-\w*[rR]|\brm\s+--recursive|\bmkfs|\bdd\b.*\bof=|\bwipefs\b|\bsgdisk\b|\bshred\b|\b(?:zfs|zpool|qm|pct|pvesm)\s+(?:destroy|free)\b|\bfind\b.*-delete\b|\b(?:lvremove|vgremove|pvremove)\b};
    push @h, { level => 'error', text => 'The command restarts or stops the host or guests.' }
        if $c =~ m{\b(?:reboot|poweroff|halt|shutdown)\b|\b(?:qm|pct)\s+(?:stop|shutdown|reboot|reset)\b};
    push @h, { level => 'error', text => 'The command runs code from the internet as root, without anybody looking at it.' }
        if $c =~ m{\b(?:curl|wget)\b.*(?:\|\s*(?:sudo\s+)?(?:ba|da|z)?sh\b|\$\()|\$\(\s*(?:curl|wget)\b|<\(\s*(?:curl|wget)\b};
    push @h, { level => 'warn', text => 'cron turns an unescaped % into a line break. Write \\% instead.' } if $c =~ /(?<!\\)%/;
    my ($first) = $c =~ /^\s*([A-Za-z0-9._+-]+)(?:\s|$)/;
    push @h, { level => 'warn', text => "'$first' is in /usr/sbin or /usr/local, which is not in the default PATH of cron. Use the full path." }
        if defined($first) && !-x "/usr/bin/$first" && !-x "/bin/$first" && grep { -x "$_/$first" } qw(/usr/sbin /sbin /usr/local/bin /usr/local/sbin);
    my $n = _cron_next($sched, 2);
    push @h, { level => 'warn', text => 'The job runs every minute. If one run takes longer, runs overlap.' }
        if @$n == 2 && $n->[1] - $n->[0] <= 60;
    push @h, { level => 'warn', text => 'The schedule never matches a real date.' } if $sched ne '@reboot' && !@$n;
    push @h, { level => 'info', text => 'Output of the command is mailed to root. Add >/dev/null 2>&1 or a log file if you do not want that.' }
        if $c !~ />/;
    return \@h;
}

sub _cron_text { # bytes -> characters for the JSON output
    my ($b) = @_;
    my $copy = $b;
    return eval { Encode::decode('UTF-8', $copy, Encode::FB_CROAK()) } // $b;
}

# Crontab of root as 'crontab -l' prints it ('' if there is none)
sub _cron_root_read {
    my ($out, $err) = ('', '');
    my $rc = run_command(['/usr/bin/crontab', '-u', 'root', '-l'], outfunc => sub { $out .= "$_[0]\n" },
        errfunc => sub { $err .= "$_[0]\n" }, noerr => 1, timeout => 10);
    die "Cannot read the crontab of root: $err\n" if $rc && $err !~ /no crontab for/;
    return $out;
}

# Jobs of one crontab text. $opt: source, file, has_user, user, editable, hidden
sub _cron_jobs_of {
    my ($text, $opt) = @_;
    my (@jobs, $nr, $comment);
    foreach my $line (split(/\n/, $text)) {
        $nr++;
        my $l = $line;
        my $enabled = 1;
        $enabled = 0 if $opt->{editable} && $l =~ s/^\Q$CRON_OFF\E\s*//;
        my $j = _cron_parse_line($l, $opt->{has_user});
        if (!$j) {
            $comment = $l =~ /^\s*#+\s*([^\s*#|].{0,200})/ ? $1 : undef; # not the ASCII art of /etc/crontab
            next;
        }
        my $hide = $opt->{hidden} ? 1 : 0;
        push @jobs, {
            source => $opt->{source}, file => $opt->{file}, line => $nr, schedule => $j->{schedule},
            user => $j->{user} || $opt->{user} || '', command => $hide ? '' : _cron_text($j->{command}),
            hidden => $hide, enabled => $enabled, editable => $opt->{editable} ? 1 : 0,
            description => $hide || !defined($comment) ? '' : _cron_text($comment),
            next => $enabled ? (_cron_next($j->{schedule}, 1)->[0] // 0) : 0, note => $opt->{note} // '',
        };
        $comment = undef;
    }
    return @jobs;
}

__PACKAGE__->register_method({
    name      => 'cron_jobs',
    path      => 'cron-jobs',
    method    => 'GET',
    proxyto   => 'node',
    protected => 1, # user crontabs are readable by root only
    description => 'All cron jobs of the node and its systemd timers. Commands from files that are not world-readable '
        . '(user crontabs) are only shown to root@pam.',
    permissions => { check => ['perm', '/nodes/{node}', ['Sys.Audit']] },
    parameters => { additionalProperties => 0, properties => { node => get_standard_option('pve-node') } },
    returns => { type => 'object' },
    code => sub {
        my $root = (PVE::RPCEnvironment::get()->get_user() // '') eq 'root@pam' ? 1 : 0;
        my $max = 256 * 1024;
        my (@jobs, @errors);

        my $rootcron = eval { _cron_root_read() };
        push @errors, $@ if $@;
        $rootcron //= '';
        push @jobs, _cron_jobs_of($rootcron, { source => 'root', file => 'crontab -e (root)', user => 'root', editable => 1, hidden => !$root });

        my @files = -f '/etc/crontab' ? (['/etc/crontab', 'system', '']) : ();
        if (opendir(my $dh, '/etc/cron.d')) {
            foreach my $n (sort readdir($dh)) {
                next if $n =~ /^\./ || !-f "/etc/cron.d/$n";
                push @files, ["/etc/cron.d/$n", 'system', $n =~ /^[A-Za-z0-9_-]+$/ ? '' : 'ignored by cron because of the file name'];
            }
            closedir($dh);
        }
        foreach my $f (@files) {
            my $text = eval { file_get_contents($f->[0], $max) };
            if ($@) { push @errors, "Cannot read $f->[0]"; next; }
            my $mode = (stat($f->[0]))[2] // 0;
            push @jobs, _cron_jobs_of($text, { source => $f->[1], file => $f->[0], has_user => 1, note => $f->[2],
                hidden => !$root && !($mode & 04) });
        }
        if (opendir(my $dh, $CRON_SPOOL)) {
            foreach my $n (sort readdir($dh)) {
                next if $n eq 'root' || $n !~ /^[A-Za-z0-9_][A-Za-z0-9_.-]*$/ || !-f "$CRON_SPOOL/$n";
                my $text = eval { file_get_contents("$CRON_SPOOL/$n", $max) } // next;
                push @jobs, _cron_jobs_of($text, { source => 'user', file => "crontab -e ($n)", user => $n, hidden => !$root });
            }
            closedir($dh);
        }
        foreach my $p (qw(hourly daily weekly monthly)) {
            opendir(my $dh, "/etc/cron.$p") or next;
            foreach my $n (sort readdir($dh)) {
                next if $n =~ /^\./ || !-f "/etc/cron.$p/$n";
                my $ok = $n =~ /^[A-Za-z0-9_-]+$/ && -x "/etc/cron.$p/$n";
                push @jobs, { source => 'scripts', file => "/etc/cron.$p", line => 0, schedule => $p, user => 'root',
                    command => _cron_text("/etc/cron.$p/$n"), hidden => 0, enabled => $ok ? 1 : 0, editable => 0,
                    description => '', next => 0, note => $ok ? '' : 'not run: not executable, or a file name run-parts skips' };
            }
            closedir($dh);
        }

        my (@timers, $json);
        eval {
            run_command(['systemctl', 'list-timers', '--all', '--output=json'], outfunc => sub { $json .= $_[0] },
                errfunc => sub {}, timeout => 15);
            foreach my $t (@{ decode_json($json // '[]') }) {
                push @timers, { unit => _cs_str($t->{unit}, 200), activates => _cs_str($t->{activates}, 200),
                    next => int(($t->{next} // 0) / 1000000), last => int(($t->{last} // 0) / 1000000) };
            }
        };
        push @errors, 'Cannot read the systemd timers' if $@;
        my $active = eval { run_command(['systemctl', 'is-active', '--quiet', 'cron.service'], noerr => 1, timeout => 10,
            outfunc => sub {}, errfunc => sub {}) };
        return { jobs => \@jobs, timers => \@timers, digest => Digest::SHA::sha1_hex($rootcron), can_edit => $root,
            cron_active => (defined($active) && $active == 0) ? 1 : 0, errors => [ map { s/\s+$//r } @errors ],
            backup_dir => $CRON_BACKUP_DIR };
    },
});

# Keep the newest backups only
sub _cron_backup {
    my ($text) = @_;
    File::Path::make_path($CRON_BACKUP_DIR, { mode => 0700 }) if !-d $CRON_BACKUP_DIR;
    # runs under $CRON_LOCK; the number keeps several changes within one second apart
    my $base = "$CRON_BACKUP_DIR/root-" . strftime('%Y%m%d-%H%M%S', localtime());
    my $n = 1;
    $n++ while -e sprintf('%s-%03d', $base, $n);
    my $file = sprintf('%s-%03d', $base, $n);
    PVE::Tools::file_set_contents($file, $text, 0600);
    opendir(my $dh, $CRON_BACKUP_DIR) or return $file;
    my @old = sort map { /^(root-[0-9]{8}-[0-9]{6}-[0-9]{3})$/ ? $1 : () } readdir($dh);
    closedir($dh);
    while (@old > $CRON_BACKUP_KEEP) {
        unlink("$CRON_BACKUP_DIR/" . shift(@old));
    }
    return $file;
}

__PACKAGE__->register_method({
    name      => 'cron_job_change',
    path      => 'cron-job',
    method    => 'POST',
    proxyto   => 'node',
    protected => 1,
    description => 'Add, change, switch on/off or delete a job in the crontab of root (root@pam only: the command runs as root). '
        . 'preview=1 changes nothing and returns the lines, the next runs and hints.',
    permissions => { check => ['perm', '/nodes/{node}', ['Sys.Modify']] },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            action => { type => 'string', enum => ['add', 'update', 'enable', 'disable', 'delete'] },
            line => { type => 'integer', minimum => 1, maximum => 100000, optional => 1, description => 'Line of the job (not for add).' },
            digest => { type => 'string', pattern => '[0-9a-f]{40}', description => 'Digest from cron-jobs; the call fails if the crontab changed since.' },
            schedule => { type => 'string', maxLength => 200, optional => 1, description => 'Five cron fields or @reboot, @hourly, @daily, ...' },
            command => { type => 'string', maxLength => 900, optional => 1 },
            comment => { type => 'string', maxLength => 200, optional => 1, description => 'Comment line above a new job (add only).' },
            preview => { type => 'boolean', optional => 1, default => 0 },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        _require_root_pam('change cron jobs');
        my $action = $param->{action};

        my $newjob;
        if ($action eq 'add' || $action eq 'update') {
            my ($sched, $cmd) = ($param->{schedule} // '', $param->{command} // '');
            foreach ($sched, $cmd) { s/^\s+|\s+$//g; }
            $sched =~ s/\s+/ /g;
            die "Invalid schedule. Use five fields (minute hour day month weekday) or \@daily, \@reboot, ...\n"
                if ($sched =~ /^\@/ && !$CRON_SHORT{$sched}) || !_cron_schedule($sched);
            die "The command is missing.\n" if $cmd eq '';
            die "The command must be one line without control characters.\n" if $cmd =~ /[\x00-\x1f\x7f]/;
            $newjob = { schedule => $sched, command => $cmd, line => Encode::encode('UTF-8', "$sched $cmd") };
        }
        my $comment = $param->{comment} // '';
        $comment =~ s/^[\s#]+|\s+$//g;
        die "Invalid comment.\n" if $comment =~ /[\x00-\x1f\x7f]/;

        my $change = sub {
            my $old = _cron_root_read();
            die "The crontab was changed in the meantime. Reload and try again.\n" if Digest::SHA::sha1_hex($old) ne $param->{digest};
            my @lines = split(/\n/, $old);
            my (@removed, @added);
            my ($sched, $cmd) = $newjob ? ($newjob->{schedule}, $newjob->{command}) : ();
            if ($action eq 'add') {
                push @added, Encode::encode('UTF-8', "# $comment") if $comment ne '';
                push @added, $newjob->{line};
                push @lines, @added;
            } else {
                my $i = ($param->{line} // die "The line is missing.\n") - 1;
                my $cur = $lines[$i] // die "No job in this line.\n";
                my $off = $cur =~ /^\Q$CRON_OFF\E/ ? 1 : 0;
                (my $plain = $cur) =~ s/^\Q$CRON_OFF\E\s*//;
                my $job = _cron_parse_line($plain, 0) // die "No job in this line.\n";
                ($sched, $cmd) = ($job->{schedule}, _cron_text($job->{command})) if !$newjob;
                push @removed, $cur;
                if ($action eq 'delete') {
                    splice(@lines, $i, 1);
                } else {
                    my $l = $action eq 'update' ? $newjob->{line} : $plain;
                    $off = 1 if $action eq 'disable';
                    $off = 0 if $action eq 'enable';
                    $lines[$i] = $off ? "$CRON_OFF $l" : $l;
                    push @added, $lines[$i];
                }
            }
            my $new = @lines ? join("\n", @lines) . "\n" : '';
            my $res = { removed => [ map { _cron_text($_) } @removed ], added => [ map { _cron_text($_) } @added ],
                next => ($action eq 'delete' || $action eq 'disable') ? [] : _cron_next($sched, 3),
                hints => ($action eq 'delete' || $action eq 'disable') ? [] : _cron_hints($sched, $cmd) };

            my $tmp = File::Temp->new(TEMPLATE => 'hotte-cron-XXXXXXXX', DIR => '/run', UNLINK => 1);
            my $path = _untaint_re($tmp->filename, qr{/run/hotte-cron-[A-Za-z0-9_]+}, 'temporary file');
            print $tmp $new;
            close($tmp) or die "Cannot write the temporary file: $!\n";
            my $err = '';
            my $rc = run_command(['/usr/bin/crontab', '-u', 'root', '-n', $path], outfunc => sub {},
                errfunc => sub { $err .= "$_[0] " }, noerr => 1, timeout => 10);
            $err =~ s/\Q$path\E/crontab/g;
            die "cron does not accept this: $err\n" if $rc;
            return { %$res, preview => 1 } if $param->{preview};

            $res->{backup} = _cron_backup($old) if $old ne '';
            run_command(['/usr/bin/crontab', '-u', 'root', $path], outfunc => sub {}, errfunc => sub {}, timeout => 10);
            die "The crontab was not saved as expected. Backup: " . ($res->{backup} // 'none') . "\n" if _cron_root_read() ne $new;
            # no command in the log, it may contain a password
            eval { PVE::Cluster::log_msg('notice', 'root@pam', "crontab of root changed in Hotte Lab Tools: $action") };
            return $res;
        };
        my $res = PVE::Tools::lock_file($CRON_LOCK, 15, $change);
        die $@ if $@;
        return $res;
    },
});

# ################################################################
# MODULE: DNS Aliases
# PVE firewall aliases only take addresses. An entry here ties a datacenter alias to a DNS name (e.g.
# dyndns): a timer on every node resolves the names every 5 minutes and updates the alias when the
# address changes. Rules use the alias as usual (dc/<alias>).
#   /etc/pve/homelab-tools/dns-aliases.json  { node, entries: { alias: { host, family, private, ip, changed, error, error_since } } }
# 'node' does the work (nodes may see different DNS answers); if it is offline another node takes over.
# If a name does not resolve, the alias keeps its last address.
# ################################################################

my $DNS_FILE = "$PROXY_CONFIG_DIR/dns-aliases.json"; # the timer unit has this path in its condition
my $DNS_MAX = 10;
my $DNS_BUDGET = 20; # seconds for one run: the API answers within 30 s
my $DNS_ALIAS_RE = qr/[A-Za-z][A-Za-z0-9_-]{1,63}/;

# Re-checked on every read: the values go to commands and to the firewall configuration.
sub _dns_config {
    my $raw = _proxy_read_json($DNS_FILE);
    my %entries;
    my $src = ref($raw->{entries}) eq 'HASH' ? $raw->{entries} : {};
    foreach my $k (sort keys %$src) {
        my $e = $src->{$k};
        my ($alias) = $k =~ /^($DNS_ALIAS_RE)$/ or next;
        next if ref($e) ne 'HASH' || lc($alias) eq 'local_network';
        my $host = eval { _dns_host($e->{host}) } // next;
        my ($ip) = ($e->{ip} // '') =~ /^([0-9A-Fa-f.:]{2,45})$/;
        my $num = sub { return ($_[0] // '') =~ /^([0-9]{1,12})$/ ? int($1) : 0 };
        $entries{$alias} = { host => $host, family => ($e->{family} // '') eq 'ipv6' ? 'ipv6' : 'ipv4',
            private => $e->{private} ? 1 : 0, ip => $ip // '', changed => $num->($e->{changed}),
            error => _cs_str($e->{error}, 300), error_since => $num->($e->{error_since}) };
        last if keys(%entries) >= $DNS_MAX;
    }
    return { node => _proxy_node_name($raw->{node}) // PVE::INotify::nodename(), entries => \%entries };
}

# Read-modify-write under the cluster lock; without entries the file goes away (and the timer stays idle).
sub _dns_update_config {
    my ($code) = @_;
    my $res = PVE::Cluster::cfs_lock_domain($PROXY_LOCK_DOMAIN, 10, sub {
        my $cfg = _dns_config();
        my $before = JSON->new->canonical->encode($cfg);
        my $r = $code->($cfg);
        if (!%{ $cfg->{entries} }) {
            unlink($DNS_FILE) if -f $DNS_FILE;
        } elsif (!-f $DNS_FILE || JSON->new->canonical->encode($cfg) ne $before) {
            mkdir($PROXY_CONFIG_DIR, 0755) if !-d $PROXY_CONFIG_DIR;
            PVE::Tools::file_set_contents($DNS_FILE, JSON->new->canonical->pretty->encode($cfg));
        }
        return $r;
    });
    die $@ if $@;
    return $res;
}

sub _dns_host {
    my ($h) = @_;
    $h = lc($h // '');
    $h =~ s/\.$//;
    my ($ok) = $h =~ /^((?:[a-z0-9_](?:[a-z0-9_-]{0,61}[a-z0-9_])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9]))$/;
    die "Invalid DNS name (a full name such as home.example.org).\n" if !defined($ok) || length($ok) > 253;
    return $ok;
}

# '' = usable, else the reason. A name must never open the firewall for a nonsense or (unless allowed) private address.
sub _dns_bad_address {
    my ($ip, $private) = @_;
    if ($ip !~ /:/) {
        my @o = split(/\./, $ip);
        return 'not a usable address' if $o[0] == 0 || $o[0] == 127 || $o[0] >= 224 || ($o[0] == 169 && $o[1] == 254);
        return 'a private address' if !$private && ($o[0] == 10 || ($o[0] == 172 && $o[1] >= 16 && $o[1] <= 31)
            || ($o[0] == 192 && $o[1] == 168) || ($o[0] == 100 && $o[1] >= 64 && $o[1] <= 127));
        return '';
    }
    my @b = unpack('C16', inet_pton(AF_INET6, $ip));
    return '' if ($b[0] & 0xe0) == 0x20;                    # 2000::/3
    return $private ? '' : 'a private address' if ($b[0] & 0xfe) == 0xfc; # fc00::/7
    return 'not a usable address';
}

# Name -> sorted usable addresses; dies with the reason.
sub _dns_resolve {
    my ($host, $family, $private) = @_;
    my %ips;
    my $rc = run_command(['timeout', '-k', '1', '4', 'getent', $family eq 'ipv6' ? 'ahostsv6' : 'ahostsv4', $host],
        outfunc => sub {
            my ($ip) = $_[0] =~ /^([0-9A-Fa-f.:]+)\s/ or return;
            my $v6 = $ip =~ /:/;
            return if ($v6 ? 'ipv6' : 'ipv4') ne $family || $ip =~ /^::ffff:/i || !inet_pton($v6 ? AF_INET6 : AF_INET, $ip);
            $ips{ lc($ip) } = 1;
        }, errfunc => sub {}, noerr => 1, timeout => 8);
    my $kind = $family eq 'ipv6' ? 'IPv6' : 'IPv4';
    die "$host: the DNS server did not answer in time\n" if $rc == 124 || $rc == 137;
    die "$host has no $kind address (or does not exist)\n" if !%ips;
    my (@ok, $why);
    foreach my $ip (sort keys %ips) {
        my $bad = _dns_bad_address($ip, $private);
        if ($bad) { $why = "$host points to $ip: $bad"; } else { push @ok, $ip; }
    }
    die "$why\n" if !@ok;
    return \@ok;
}

sub _dns_fw_aliases {
    require PVE::Firewall;
    return PVE::Firewall::load_clusterfw_conf()->{aliases} // {};
}

# Files that use the datacenter alias in a rule or IP set.
sub _dns_alias_refs {
    my ($alias) = @_;
    my @refs;
    foreach my $f ($FW_CLUSTER_FILE, glob('/etc/pve/nodes/*/host.fw'), glob('/etc/pve/firewall/[0-9]*.fw')) {
        my $text = -f $f ? eval { file_get_contents($f, 4 * 1024 * 1024) } // '' : '';
        my ($n, $section) = (0, '');
        foreach my $line (split(/\n/, $text)) {
            if ($line =~ /^\s*\[([A-Za-z]+)/) { $section = lc($1); next; }
            next if $section eq 'aliases' || $section eq 'options';
            (my $l = $line) =~ s/#.*//;
            $n++ if $l =~ m{(?:^|[\s,!])(?:dc/)?\Q$alias\E(?=[\s,]|$)}i;
        }
        push @refs, { file => $f =~ m{([^/]+/host\.fw|[^/]+)$} ? "$1" : 'firewall', count => $n } if $n;
    }
    return \@refs;
}

# One run: resolve, compare with the alias in PVE (not with our state: a restored or edited
# cluster.fw heals itself), update. $force: this node takes over the work.
sub _dns_run {
    my ($force) = @_;
    return { skipped => 'no entries' } if !-f $DNS_FILE;
    return { skipped => 'no quorum' } if !PVE::Cluster::check_cfs_quorum(1);
    my $cfg = _dns_config();
    my $me = PVE::INotify::nodename();
    if (!$force && $cfg->{node} ne $me) {
        my $m = (PVE::Cluster::get_members() // {})->{ $cfg->{node} };
        return { skipped => "node $cfg->{node} does it" } if $m && $m->{online};
    }
    my $deadline = time() + $DNS_BUDGET;
    my $aliases = _dns_fw_aliases();
    my (%result, @changed);
    foreach my $alias (sort keys %{ $cfg->{entries} }) {
        last if time() > $deadline - 8;
        my $e = $cfg->{entries}->{$alias};
        my $r = { host => $e->{host}, ip => $e->{ip}, error => '' };
        eval {
            my $cur = $aliases->{ lc($alias) } or die "the alias '$alias' does not exist in the Datacenter firewall any more\n";
            my $ips = _dns_resolve($e->{host}, $e->{family}, $e->{private});
            # several addresses: stay with the current one as long as it is in the answer
            my ($ip) = grep { $_ eq lc($cur->{cidr} // '') } @$ips;
            if (!defined($ip)) {
                $ip = $ips->[0];
                PVE::API2::Firewall::ClusterAliases->update_alias({ name => $cur->{name}, cidr => $ip });
                push @changed, "$alias: $cur->{cidr} -> $ip";
                eval { PVE::Cluster::log_msg('notice', 'root@pam', "firewall alias $alias ($e->{host}): $cur->{cidr} -> $ip") };
            }
            $r->{ip} = $ip;
        };
        if (my $err = $@) {
            $err = "$err";
            $err =~ s/\s+/ /g;
            $err =~ s/ $//;
            $r->{error} = _cs_str($err, 300);
        }
        $result{$alias} = $r;
    }
    _dns_update_config(sub {
        my ($c) = @_;
        $c->{node} = $me;
        foreach my $alias (keys %result) {
            my ($e, $r) = ($c->{entries}->{$alias}, $result{$alias});
            next if !$e || $e->{host} ne $r->{host};
            $e->{changed} = time() if $e->{ip} ne $r->{ip};
            $e->{ip} = $r->{ip};
            $e->{error_since} = $r->{error} ? ($e->{error_since} || time()) : 0;
            $e->{error} = $r->{error};
        }
    });
    return { changed => \@changed, failed => [ map { "$_: $result{$_}->{error}" } grep { $result{$_}->{error} } sort keys %result ] };
}

sub _dns_load_api { require PVE::API2::Firewall::Aliases; return 1; }

__PACKAGE__->register_method({
    name      => 'dns_aliases',
    path      => 'dns-aliases',
    method    => 'GET',
    protected => 1,
    proxyto   => 'node',
    description => 'Datacenter firewall aliases that follow a DNS name: configuration, current address, errors, usage.',
    permissions => { check => ['perm', '/', ['Sys.Audit']] },
    parameters => { additionalProperties => 0, properties => { node => get_standard_option('pve-node') } },
    returns => { type => 'object' },
    code => sub {
        my $cfg = _dns_config();
        my $aliases = _dns_fw_aliases();
        my @list;
        foreach my $alias (sort keys %{ $cfg->{entries} }) {
            my $cur = $aliases->{ lc($alias) };
            push @list, { alias => $alias, %{ $cfg->{entries}->{$alias} }, exists => $cur ? 1 : 0,
                cidr => $cur ? "$cur->{cidr}" : '', refs => _dns_alias_refs($alias) };
        }
        my $timer = eval { run_command(['systemctl', 'is-active', '--quiet', 'hotte-pve-tools-dns.timer'], noerr => 1,
            timeout => 10, outfunc => sub {}, errfunc => sub {}) };
        my $fw = _fw_get_option(-f $FW_CLUSTER_FILE ? file_get_contents($FW_CLUSTER_FILE, 4 * 1024 * 1024) : '', 'enable') // '0';
        return { entries => \@list, node => $cfg->{node}, this_node => PVE::INotify::nodename(), max => $DNS_MAX,
            timer_active => (defined($timer) && $timer == 0) ? 1 : 0, firewall_enabled => $fw eq '1' ? 1 : 0,
            other_aliases => [ map { { name => $_->{name}, cidr => $_->{cidr} } } map { $aliases->{$_} }
                grep { my $n = $_; $n ne 'local_network' && !grep { lc($_) eq $n } keys %{ $cfg->{entries} } } sort keys %$aliases ] };
    },
});

__PACKAGE__->register_method({
    name      => 'dns_alias_add',
    path      => 'dns-alias',
    method    => 'POST',
    protected => 1,
    proxyto   => 'node',
    description => 'Tie a datacenter firewall alias to a DNS name. The name must resolve now. An existing alias is only '
        . 'taken over with adopt=1. preview=1 changes nothing.',
    permissions => { check => ['perm', '/', ['Sys.Modify']] },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            alias => { type => 'string', pattern => '[A-Za-z][A-Za-z0-9_-]{1,63}' },
            host => { type => 'string', maxLength => 254, description => 'DNS name, e.g. home.example.org' },
            family => { type => 'string', enum => ['ipv4', 'ipv6'], optional => 1, default => 'ipv4' },
            private => { type => 'boolean', optional => 1, default => 0, description => 'Accept private addresses from DNS.' },
            adopt => { type => 'boolean', optional => 1, default => 0, description => 'Take over an existing alias; its address is replaced.' },
            preview => { type => 'boolean', optional => 1, default => 0 },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $alias = $param->{alias};
        die "'local_network' defines who may manage the hosts and cannot follow a DNS name.\n" if lc($alias) eq 'local_network';
        my $host = _dns_host($param->{host});
        my $family = $param->{family} // 'ipv4';
        my $private = $param->{private} ? 1 : 0;
        my $check = sub {
            my ($cfg) = @_;
            die "The alias '$alias' already follows a DNS name. Remove that entry first.\n"
                if grep { lc($_) eq lc($alias) } keys %{ $cfg->{entries} };
            die "At most $DNS_MAX names.\n" if keys(%{ $cfg->{entries} }) >= $DNS_MAX;
        };
        $check->(_dns_config());
        my $ips = _dns_resolve($host, $family, $private);
        my $cur = _dns_fw_aliases()->{ lc($alias) };
        my ($ip) = grep { $cur && $_ eq lc($cur->{cidr} // '') } @$ips;
        $ip //= $ips->[0];
        my $res = { alias => $cur ? $cur->{name} : $alias, host => $host, ip => $ip, addresses => $ips, exists => $cur ? 1 : 0,
            old => $cur ? "$cur->{cidr}" : '', refs => $cur ? _dns_alias_refs($alias) : [] };
        return { %$res, preview => 1 } if $param->{preview};
        die "The alias '$alias' already exists ($cur->{cidr}). Use adopt to take it over.\n" if $cur && !$param->{adopt};

        _dns_load_api();
        _dns_update_config(sub {
            my ($cfg) = @_;
            $check->($cfg);
            if ($cur) {
                PVE::API2::Firewall::ClusterAliases->update_alias({ name => $cur->{name}, cidr => $ip }) if lc($cur->{cidr}) ne $ip;
            } else {
                PVE::API2::Firewall::ClusterAliases->create_alias({ name => $alias, cidr => $ip, comment => "follows $host (Hotte Lab Tools)" });
            }
            $cfg->{node} = PVE::INotify::nodename() if !%{ $cfg->{entries} };
            $cfg->{entries}->{ $res->{alias} } = { host => $host, family => $family, private => $private, ip => $ip,
                changed => time(), error => '', error_since => 0 };
        });
        return $res;
    },
});

__PACKAGE__->register_method({
    name      => 'dns_alias_remove',
    path      => 'dns-alias',
    method    => 'DELETE',
    protected => 1,
    proxyto   => 'node',
    description => 'Stop following the DNS name. The alias stays with its last address unless remove-alias=1 '
        . '(refused while a rule or IP set uses it).',
    permissions => { check => ['perm', '/', ['Sys.Modify']] },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            alias => { type => 'string', pattern => '[A-Za-z][A-Za-z0-9_-]{1,63}' },
            'remove-alias' => { type => 'boolean', optional => 1, default => 0 },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        my $alias = $param->{alias};
        _dns_load_api();
        _dns_update_config(sub {
            my ($cfg) = @_;
            die "No such entry.\n" if !$cfg->{entries}->{$alias};
            if ($param->{'remove-alias'} && _dns_fw_aliases()->{ lc($alias) }) {
                my $refs = _dns_alias_refs($alias);
                die "The alias is still used in: " . join(', ', map { $_->{file} } @$refs) . ". Remove those rules first or keep the alias.\n" if @$refs;
                PVE::API2::Firewall::ClusterAliases->remove_alias({ name => $alias });
            }
            delete $cfg->{entries}->{$alias};
        });
        return { success => 1 };
    },
});

__PACKAGE__->register_method({
    name      => 'dns_alias_run',
    path      => 'dns-alias-run',
    method    => 'POST',
    protected => 1,
    proxyto   => 'node',
    description => 'Resolve the names now and update changed aliases (called by the timer every 5 minutes). '
        . 'Without force only the responsible node works.',
    permissions => { check => ['perm', '/', ['Sys.Modify']] },
    parameters => {
        additionalProperties => 0,
        properties => {
            node => get_standard_option('pve-node'),
            force => { type => 'boolean', optional => 1, default => 0, description => 'Run on this node, which then stays responsible.' },
        },
    },
    returns => { type => 'object' },
    code => sub {
        my ($param) = @_;
        _dns_load_api();
        return _dns_run($param->{force});
    },
});

# ################################################################
# HELPER FUNCTIONS
# ################################################################

# ---- Storage helpers ----

# Only /proc/mounts: a stat() of a hung hard NFS mount would block this worker.
sub _is_mounted {
    my ($path) = @_;
    return 0 unless defined $path && length($path);
    my $mounts = '';
    # explicit limit: the default is too small for hosts with many mounts (ZFS datasets, CTs)
    eval { $mounts = file_get_contents('/proc/mounts', 16 * 1024 * 1024); };
    if ($@) {
        warn "could not read /proc/mounts: $@";
        return 0;
    }
    $path =~ s|/+$||;
    foreach my $line (split(/\n/, $mounts)) {
        my @fields = split(/\s+/, $line);
        my $mp = $fields[1] // '';
        $mp =~ s/\\([0-7]{3})/chr(oct($1))/ge; # /proc/mounts escapes space, tab, newline, backslash
        $mp =~ s|/+$||;
        return 1 if $mp eq $path;
    }
    return 0;
}

# stat() in a child process with a hard limit: on a hung mount stat sleeps uninterruptibly,
# alarm() cannot break that, and the API worker would hang. NFS/CIFS waits are killable.
# Any failure counts: a hang (timeout 124/137) as well as an immediate error such as
# ESTALE (stale file handle), EHOSTDOWN or ENOTCONN, where stat exits with 1.
sub _is_stale {
    my ($path) = @_;
    my $rc = eval {
        run_command(['timeout', '-k', '1', '3', 'stat', '-f', '-t', '--', $path],
            outfunc => sub {}, errfunc => sub {}, noerr => 1, timeout => 8);
    };
    return 1 if $@; # run_command itself timed out
    return ($rc // 0) != 0 ? 1 : 0;
}

# Is the share of a network storage usable? Same checks as PVE's check_connection (which
# activate_storage runs), but with the reason. Returns undef if OK, else a short text.
sub _storage_probe {
    my ($sid, $scfg) = @_;
    my $server = $scfg->{server} // '';
    return 'no server configured' if $server eq '';
    if ($scfg->{type} eq 'cifs') {
        my $share = $scfg->{share} // '';
        my @cmd = ('/usr/bin/smbclient', "//$server/$share", '-d', '0');
        my $v = $scfg->{smbversion} // 'default';
        push @cmd, '-m', 'smb' . int($1) if $v =~ /^(\d)/;
        my $cred = "/etc/pve/priv/storage/$sid.pw";
        if (defined($scfg->{username}) && -f $cred) {
            push @cmd, '-U', $scfg->{username}, '-A', $cred;
            push @cmd, '-W', $scfg->{domain} if $scfg->{domain};
        } else {
            push @cmd, '-U', 'Guest', '-N';
        }
        push @cmd, '-c', 'echo 1 0';
        return 'smbclient is not installed' if !-x $cmd[0];
        my $out = '';
        my $ok = eval {
            run_command(\@cmd, timeout => 10, outfunc => sub { $out .= "$_[0]\n" }, errfunc => sub { $out .= "$_[0]\n" });
            1;
        };
        return undef if $ok;
        my $user = $scfg->{username} // 'Guest';
        return "share '$share' does not exist on $server (renamed, removed or disabled on the server?)"
            if $out =~ /NT_STATUS_BAD_NETWORK_NAME/;
        return "login as '$user' failed on $server (wrong password or user?)"
            if $out =~ /NT_STATUS_(?:LOGON_FAILURE|WRONG_PASSWORD|ACCOUNT_\w+|PASSWORD_\w+)/;
        return "access to '$share' denied for '$user' on $server" if $out =~ /NT_STATUS_ACCESS_DENIED/;
        return "SMB server $server not reachable (port 445)"
            if $out =~ /NT_STATUS_(?:CONNECTION_REFUSED|IO_TIMEOUT|HOST_UNREACHABLE|NETWORK_UNREACHABLE|CONNECTION_\w+)/
            || ($@ // '') =~ /timeout|got timeout/i;
        return "SMB version not accepted by $server (option smbversion)"
            if $out =~ /protocol negotiation failed|NT_STATUS_NOT_SUPPORTED|NT_STATUS_INVALID_NETWORK_RESPONSE/i;
        my ($nt) = $out =~ /(NT_STATUS_\w+)/;
        if (!$nt) {
            # smbclient -d 0 often prints nothing when the host is down
            require IO::Socket::IP;
            my $sock = IO::Socket::IP->new(PeerHost => $server, PeerPort => 445, Proto => 'tcp', Timeout => 5);
            return "SMB server $server not reachable (port 445)" if !$sock;
            close($sock);
        }
        my $last = (grep { /\S/ } split(/\n/, $out))[-1] // "$@";
        $last =~ s/\s+$//;
        return "SMB check of //$server/$share failed: " . ($nt // substr($last, 0, 200));
    }
    if ($scfg->{type} eq 'nfs') {
        my $export = $scfg->{export} // '';
        my $opts = $scfg->{options} // '';
        if ($opts =~ /vers=4/) {
            # NFSv4-only servers often do not answer showmount; PVE checks port 2049
            require IO::Socket::IP;
            my $sock = IO::Socket::IP->new(PeerHost => $server, PeerPort => 2049, Proto => 'tcp', Timeout => 5);
            return "NFS server $server not reachable (port 2049)" if !$sock;
            close($sock);
            return undef;
        }
        return undef if !-x '/sbin/showmount'; # cannot check, let PVE try
        my $out = '';
        my $ok = eval {
            run_command(['/sbin/showmount', '--no-headers', '--exports', $server], timeout => 10,
                outfunc => sub { $out .= "$_[0]\n" }, errfunc => sub { $out .= "$_[0]\n" });
            1;
        };
        if (!$ok) {
            my $last = (grep { /\S/ } split(/\n/, $out))[-1] // "$@";
            $last =~ s/\s+$//;
            return "NFS server $server does not answer (showmount: " . substr($last, 0, 200) . ")";
        }
        # a subdirectory of an exported path can be mounted too; an empty list (hidden exports) is not judged
        my @exports = map { my $e = (split(/\s+/, $_))[0]; $e =~ s|/+$||; $e } grep { /^\s*\// } split(/\n/, $out);
        (my $want = $export) =~ s|/+$||;
        return "export '$export' is not offered by $server (renamed or removed on the server?)"
            if $want ne '' && @exports && !grep { $want eq $_ || $_ eq '' || index($want, "$_/") == 0 } @exports;
        return undef;
    }
    return undef;
}

# Storages that live on another machine (network/SAN). lvm only if it sits on iSCSI (base) or is shared.
sub _storage_is_network {
    my ($scfg) = @_;
    my $t = $scfg->{type} // '';
    return 1 if $t =~ /^(?:nfs|cifs|cephfs|glusterfs|iscsi|iscsidirect|rbd|zfs|pbs)$/;
    return 1 if $t eq 'lvm' && ($scfg->{base} || $scfg->{shared});
    return 0;
}

# What every guest has on which storage, from the guest configs (current config, not snapshots).
# Returns { sid => [ { vmid, node, type, name, template, uses => [text, ...] } ] }.
sub _storage_guest_usage {
    my ($cfg) = @_;
    my $ids = $cfg->{ids} // {};
    # path-based storages: bind mounts of containers below their path
    my @paths;
    foreach my $sid (keys %$ids) {
        my $t = $ids->{$sid}->{type} // '';
        next if $t !~ /^(?:nfs|cifs|cephfs|glusterfs|dir|btrfs)$/;
        my $path = $ids->{$sid}->{path} // "/mnt/pve/$sid";
        $path =~ s|/+$||;
        push @paths, [$sid, $path] if $path ne '';
    }
    my $volsid = sub {
        my ($v) = @_;
        return undef if !defined($v);
        $v =~ s/^(?:file|volume)=//;
        return $1 if $v =~ /^([A-Za-z][A-Za-z0-9\-_.]*[A-Za-z0-9]):/ && $ids->{$1};
        return undef;
    };
    my $res = {};
    my $vmlist = (PVE::Cluster::get_vmlist() // {})->{ids} // {};
    foreach my $vmid (sort { $a <=> $b } keys %$vmlist) {
        my $vm = $vmlist->{$vmid};
        my $type = $vm->{type} // '';
        my $node = $vm->{node} // '';
        next if $type !~ /^(?:qemu|lxc)$/ || $node !~ /^[A-Za-z0-9.\-]+$/ || $vmid !~ /^\d+$/;
        my $dir = $type eq 'qemu' ? 'qemu-server' : 'lxc';
        my $file = "/etc/pve/nodes/$node/$dir/$vmid.conf";
        my $raw = eval { file_get_contents($file, 1024 * 1024) } // next;
        my (%conf, %uses);
        foreach my $line (split(/\n/, $raw)) {
            last if $line =~ /^\[/; # snapshots follow
            next if $line =~ /^\s*(?:#|$)/;
            my ($k, $v) = $line =~ /^([a-z][a-z0-9_]*):\s*(.*?)\s*$/ or next;
            $conf{$k} = $v;
        }
        my $add = sub { my ($sid, $what) = @_; push @{ $uses{$sid} }, $what if defined($sid); };
        foreach my $k (sort keys %conf) {
            my $v = $conf{$k};
            my $first = (split(/,/, $v))[0];
            if ($type eq 'qemu' && $k =~ /^(?:ide|sata|scsi|virtio)\d+$|^efidisk0$|^tpmstate0$|^unused\d+$/) {
                my $sid = $volsid->($first) // next;
                my $what = $first =~ /:iso\// ? "ISO ($k)"
                    : $first =~ /cloudinit/ ? "cloud-init drive ($k)"
                    : $k =~ /^unused/ ? "unused disk ($k)"
                    : $k eq 'efidisk0' ? 'EFI disk' : $k eq 'tpmstate0' ? 'TPM state' : "disk $k";
                $add->($sid, $what);
            } elsif ($type eq 'lxc' && $k =~ /^(?:rootfs|mp\d+|unused\d+)$/) {
                (my $vol = $first) =~ s/^volume=//;
                if (my $sid = $volsid->($vol)) {
                    $add->($sid, $k eq 'rootfs' ? 'root disk' : $k =~ /^unused/ ? "unused disk ($k)" : "mount point $k");
                } elsif ($vol =~ m|^/|) {
                    foreach my $p (@paths) {
                        next if $vol ne $p->[1] && index($vol, "$p->[1]/") != 0;
                        $add->($p->[0], "bind mount $k ($vol)");
                    }
                }
            } elsif ($k eq 'hookscript') {
                $add->($volsid->($v), 'hook script');
            } elsif ($k eq 'cicustom') {
                foreach my $part (split(/,/, $v)) {
                    my ($ck, $cv) = $part =~ /^(\w+)=(.*)$/ or next;
                    $add->($volsid->($cv), "cloud-init $ck snippet");
                }
            } elsif ($type eq 'qemu' && $k eq 'vmstate') {
                $add->($volsid->($v), 'saved RAM state');
            }
        }
        next if !%uses;
        my $name = $conf{name} // $conf{hostname} // '';
        foreach my $sid (keys %uses) {
            push @{ $res->{$sid} }, {
                vmid => int($vmid), node => $node, type => $type, name => $name,
                template => ($conf{template} // '') =~ /^1/ ? 1 : 0, uses => $uses{$sid},
            };
        }
    }
    return $res;
}

# Backup jobs per target storage from /etc/pve/jobs.cfg: { sid => [ { id, enabled, schedule, comment } ] }
sub _storage_backup_jobs {
    my $res = {};
    my $file = '/etc/pve/jobs.cfg';
    return $res if !-f $file;
    my $raw = file_get_contents($file, 4 * 1024 * 1024);
    my $cur;
    my $flush = sub {
        return if !$cur || !defined($cur->{storage});
        push @{ $res->{ $cur->{storage} } }, {
            id => $cur->{id}, enabled => ($cur->{enabled} // 1) ? 1 : 0,
            schedule => $cur->{schedule} // '', comment => $cur->{comment} // '',
        };
    };
    foreach my $line (split(/\n/, $raw)) {
        if ($line =~ /^(\S+):\s*(\S+)\s*$/) {
            $flush->();
            $cur = $1 eq 'vzdump' ? { id => $2 } : undef;
        } elsif ($cur && $line =~ /^\s+(storage|enabled|schedule|comment)\s+(.*?)\s*$/) {
            $cur->{$1} = $2;
        }
    }
    $flush->();
    return $res;
}

# Storage not restricted to other nodes (storage.cfg 'nodes'; parsed as a hash, older code as a string)
sub _storage_on_node {
    my ($scfg, $node) = @_;
    my $nodes = $scfg->{nodes};
    return 1 if !$nodes;
    return $nodes->{$node} ? 1 : 0 if ref($nodes) eq 'HASH';
    return (grep { $_ eq $node } split(/[,;\s]+/, $nodes)) ? 1 : 0;
}

# NFS/CIFS storages are mounted by PVE at <path> (default /mnt/pve/<storage>).
sub _storage_mountpoint {
    my ($cfg, $sid) = @_;
    my $scfg = $cfg->{ids}->{$sid};
    return $scfg->{path} // "/mnt/pve/$sid";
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
    while (my $dent = readdir($dh)) {
        my ($entry) = $dent =~ /^(\d+)$/ or next; # untaint (readdir)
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
    while (my $dent = readdir($dh)) {
        my ($entry) = $dent =~ /^(\d+)$/ or next; # untaint (readdir)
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

# ---- vzdump temp file cleanup (Backup Force Stop, action "kill") ----
#
# vzdump (pve-manager PVE/VZDump.pm) leaves these behind when it is killed:
#   <dumpdir>/vzdump-<qemu|lxc>-<vmid>-<YYYY_MM_DD-HH_MM_SS>.tmp   directory (qemu always; lxc on POSIX fs)
#   <dumpdir>/vzdump-<qemu|lxc>-<vmid>-<YYYY_MM_DD-HH_MM_SS>.dat   partial archive
#   <tmpdir|/var/tmp>/vzdumptmp<pid>_<vmid>                        directory (--tmpdir, PBS, non-POSIX dumpdir)
# <dumpdir> is the backup directory of the target storage unless --dumpdir/--tmpdir/vzdump.conf say otherwise.
# Only these exact names are ever removed (never archives .vma/.tar/.zst, never .log) and only if they
# were modified after the task started.
my $VZDUMP_TS_RE = qr/[0-9]{4}_[0-9]{2}_[0-9]{2}-[0-9]{2}_[0-9]{2}_[0-9]{2}/;
my $SAFE_DIR_RE  = qr{/[A-Za-z0-9 _.,:@%+=~/-]*};

# Absolute directory without "..", untainted; undef otherwise.
sub _clean_abs_dir {
    my ($dir) = @_;
    return undef if !defined($dir) || $dir !~ /^($SAFE_DIR_RE)\z/;
    my $clean = $1;
    return undef if $clean =~ m{(^|/)\.\.(/|$)};
    $clean =~ s{(?<=.)/+$}{};
    return $clean;
}

# Backup directory of a directory-type storage (PBS and other path-less storages: undef).
sub _storage_backup_dir {
    my ($cfg, $sid) = @_;
    my $scfg = $cfg->{ids}->{$sid} or return undef;
    return undef if !$scfg->{path};
    my $dir = eval { PVE::Storage::get_backup_dir($cfg, $sid) };
    return _clean_abs_dir($dir);
}

# Options of a vzdump command line (argv elements or whitespace-split text).
sub _parse_vzdump_args {
    my (@tok) = @_;
    my %o = (vmids => {}, all => 0);
    s/^'(.*)'$/$1/ foreach @tok;
    for (my $i = 0; $i < @tok; $i++) {
        my $t = $tok[$i] // '';
        if ($t =~ /^--([a-z-]+)$/) {
            my $name = $1;
            my $val = ($i + 1 < @tok && $tok[$i + 1] !~ /^--/) ? $tok[++$i] : undef;
            if ($name eq 'all') {
                $o{all} = 1 if !defined($val) || $val ne '0';
            } elsif ($name eq 'vmid' && defined($val)) {
                $o{vmids}->{$1} = 1 while $val =~ /([0-9]{3,9})/g;
            } elsif (($name eq 'storage' || $name eq 'dumpdir' || $name eq 'tmpdir') && defined($val)) {
                $o{$name} //= $val;
            }
        } elsif ($t =~ /^[0-9]{3,9}(?:,[0-9]{3,9})*$/) {
            $o{vmids}->{$1} = 1 while $t =~ /([0-9]{3,9})/g;
        }
    }
    return \%o;
}

# "tmpdir", "dumpdir" and "storage" defaults of /etc/vzdump.conf
sub _read_vzdump_conf {
    my $content = eval { file_get_contents('/etc/vzdump.conf') } // '';
    my %conf;
    foreach my $line (split(/\n/, $content)) {
        $conf{$1} = $2 if $line =~ /^(tmpdir|dumpdir|storage):\s*(\S+)\s*$/;
    }
    return \%conf;
}

# Collect, BEFORE the processes are killed, which guests/directories a backup used.
# Sources: command line of the processes (CLI vzdump), the "starting new backup job: vzdump ..." line of
# the task log (GUI/scheduled jobs: the worker's cmdline only says "task UPID:..."), /etc/vzdump.conf.
sub _vzdump_tmp_context {
    my ($task, $pids, $vmid, $upid) = @_;

    my @parsed;
    foreach my $pid (@$pids) {
        push @parsed, _parse_vzdump_args(_read_cmdline($pid));
    }
    if ($upid) {
        my $logfile = (PVE::Tools::upid_decode($upid, 1))[1];
        if ($logfile && open(my $fh, '<', $logfile)) {
            my $n = 0;
            while (my $line = <$fh>) {
                if ($line =~ /starting new backup job: (vzdump\b.*)$/) {
                    push @parsed, _parse_vzdump_args(split(' ', $1));
                    last;
                }
                last if ++$n > 60;
            }
            close($fh);
        }
    }

    my %ctx = (vmids => {}, all => 0, pids => {}, dirs => []);
    foreach my $o (@parsed) {
        $ctx{vmids}->{$_} = 1 foreach keys %{$o->{vmids}};
        $ctx{all} = 1 if $o->{all};
        foreach my $k (qw(storage dumpdir tmpdir)) {
            $ctx{$k} //= $o->{$k};
        }
    }
    $ctx{vmids}->{$vmid} = 1 if $vmid;
    my $conf = _read_vzdump_conf();
    if (!$ctx{storage} && !$ctx{dumpdir}) {
        # a configured default only applies if the job did not name a target
        $ctx{storage} = $conf->{storage};
        $ctx{dumpdir} = $conf->{dumpdir};
    }
    $ctx{tmpdir} //= $conf->{tmpdir};

    # all processes of the job (the kill loop kills these) - used to spot *other* running backups
    foreach my $pid (@$pids) {
        $ctx{pids}->{$pid} = 1;
        $ctx{pids}->{$_} = 1 foreach _get_child_pids($pid);
    }

    # Only files modified after the task started. UPID start time, else the process start time.
    my $start = $task ? $task->{starttime} : undef;
    foreach my $pid (@$pids) {
        my $s = _get_pid_starttime($pid);
        $start = $s if $s && (!$start || $s < $start);
    }
    $ctx{start} = ($start || (time() - 86400)) - 5;

    # candidate directories
    my @dirs;
    push @dirs, $ctx{tmpdir};
    push @dirs, $ctx{dumpdir};
    my $cfg = eval { PVE::Storage::config() };
    if ($cfg) {
        if ($ctx{storage}) {
            push @dirs, _storage_backup_dir($cfg, $ctx{storage}) if $ctx{storage} =~ /^[A-Za-z][A-Za-z0-9_.-]*\z/;
        } elsif (!$ctx{dumpdir}) {
            # target unknown (process already gone): all directory storages that hold backups
            foreach my $sid (sort keys %{$cfg->{ids}}) {
                my $scfg = $cfg->{ids}->{$sid};
                next if $scfg->{disable} || !$scfg->{content} || !$scfg->{content}->{backup};
                push @dirs, _storage_backup_dir($cfg, $sid);
            }
        }
    }
    push @dirs, '/var/tmp';

    my %seen;
    foreach my $d (@dirs) {
        my $clean = _clean_abs_dir($d) or next;
        next if $seen{$clean}++ || !-d $clean;
        push @{$ctx{dirs}}, $clean;
    }
    return \%ctx;
}

# Remove leftover temp files/dirs described by the context. Returns (\@removed_paths, $note).
sub _cleanup_vzdump_tmp {
    my ($ctx, $killed) = @_;
    my @removed;
    return (\@removed, undef) if !$ctx;
    return (\@removed, 'Guests of the job unknown, temp files not cleaned')
        if !$ctx->{all} && !%{$ctx->{vmids}};

    my %ours = (%{$ctx->{pids}}, map { $_ => 1 } @{$killed // []});
    if ($ctx->{all}) {
        # without a VMID list only the modification time identifies our files: never do that
        # while another backup is running (its fresh temp files would match as well)
        my @others = grep { !$ours{$_} && _pid_alive($_) } _find_vzdump_pids(undef);
        return (\@removed, 'Another backup is running, temp files of this "all guests" job not cleaned')
            if @others;
    }

    foreach my $dir (@{$ctx->{dirs}}) {
        opendir(my $dh, $dir) or next;
        my @entries = readdir($dh);
        closedir($dh);
        foreach my $dent (@entries) {
            # regex captures untaint the readdir() results
            my ($name, $vm, $kind);
            # vzdump replaces only the last extension: "...vma.zst" -> "...vma.dat", "...vma" -> "....dat"
            if ($dent =~ /^(vzdump-(?:qemu|lxc)-([0-9]+)-${VZDUMP_TS_RE}(?:\.(tmp)|(?:\.(?:vma|tar))?\.(dat)))\z/) {
                ($name, $vm, $kind) = ($1, $2, $3 // $4);
            } elsif ($dent =~ /^(vzdumptmp([0-9]+)_([0-9]+))\z/) {
                ($name, $vm, $kind) = ($1, $3, 'tmpdir');
                next if $ours{$2} ? 0 : _pid_alive($2); # belongs to another running process
            } else {
                next;
            }
            next if !$ctx->{all} && !$ctx->{vmids}->{int($vm)};

            my $path = "$dir/$name";
            my @st = lstat($path) or next;
            next if -l _;                       # never follow symlinks
            next if $st[9] < $ctx->{start};     # older than the task: not ours
            if ($kind eq 'dat') {
                next if !-f _;
                unlink($path);
            } else {
                next if !-d _;
                File::Path::remove_tree($path, { error => \my $err });
            }
            push @removed, $path if !-e $path;
        }
    }
    return (\@removed, undef);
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
