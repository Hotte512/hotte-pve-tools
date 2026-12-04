package PVE::Cluster;

# Minimal stand-in for pve-cluster, only for tests/perl-check.sh (compile + schema check without a PVE host).
# Never installed; the real module comes from the pve-cluster package.

use strict;
use warnings;

sub cfs_read_file { return {}; }
sub cfs_write_file { return; }
sub cfs_register_file { return; }
sub get_vmlist { return { ids => {} }; }
sub get_members { return {}; }
sub get_nodelist { return []; }
sub check_cfs_quorum { return 1; }

sub cfs_lock_domain {
    my ($domain, $timeout, $code, @param) = @_;
    return $code->(@param);
}

sub cfs_lock_firewall {
    my ($scope, $timeout, $code, @param) = @_;
    return $code->(@param);
}

1;
