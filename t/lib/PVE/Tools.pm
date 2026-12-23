package PVE::Tools;
# test stub used by t/unit-test.pl (never installed on a real PVE host)
use strict;
use warnings;

our %FILES;
our @CALLS;
our $RUN_HOOK;
our $READ_HOOK;

sub file_get_contents {
    my ($path) = @_;
    if ($READ_HOOK) {
        my $r = $READ_HOOK->($path);
        return $r if defined $r;
    }
    die "stub file_get_contents: $path: No such file\n" if !exists $FILES{$path};
    return $FILES{$path};
}

sub file_set_contents {
    my ($path, $data, $perm) = @_;
    $FILES{$path} = $data;
    return 1;
}

sub run_command {
    my ($cmd, %param) = @_;
    push @CALLS, [@$cmd];
    die "stub run_command: no RUN_HOOK configured (cmd: @$cmd)\n" if !$RUN_HOOK;
    my $rc = $RUN_HOOK->($cmd, %param);
    die "command '@$cmd' failed: exit code $rc\n" if $rc;
    return 0;
}

1;
