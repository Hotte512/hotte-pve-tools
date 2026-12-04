package PVE::Storage;

# Minimal stand-in for pve-storage, only for tests/perl-check.sh. Never installed.

use strict;
use warnings;

sub config { return { ids => {} }; }
sub activate_storage { return; }
sub get_backup_dir { return '/var/lib/vz/dump'; }

1;
