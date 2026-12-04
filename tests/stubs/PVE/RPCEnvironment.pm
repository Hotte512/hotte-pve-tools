package PVE::RPCEnvironment;

# Minimal stand-in for pve-access-control, only for tests/perl-check.sh. Never installed.

use strict;
use warnings;

my $env;

sub get {
    $env //= bless { user => 'root@pam' }, __PACKAGE__;
    return $env;
}

sub get_user { return $_[0]->{user}; }
sub get_client_ip { return '127.0.0.1'; }
sub check { return 1; }
sub check_any { return 1; }
sub check_full { return 1; }
sub warn { return; }

sub fork_worker {
    my ($self, $type, $id, $user, $code) = @_;
    return "UPID:stub:$type";
}

1;
