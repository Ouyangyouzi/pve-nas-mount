package PVE::LXC::Config;
# test stub used by t/unit-test.pl (never installed on a real PVE host)
use strict;
use warnings;

our %CONFIGS;    # vmid => { key => value }

sub load_config {
    my ($class, $vmid) = @_;
    my $conf = $CONFIGS{$vmid};
    die "Configuration file for $vmid does not exist\n" if !$conf;
    return { %$conf };
}

sub write_config {
    my ($class, $vmid, $conf) = @_;
    $CONFIGS{$vmid} = { %$conf };
    return;
}

1;
