#!/usr/bin/perl

# Offline unit tests for pve-nas-mount (no PVE host required).
#
#   perl t/unit-test.pl
#
# PVE::Tools is replaced by t/lib/PVE/Tools.pm, which keeps files in memory
# and delegates external commands to $RUN_HOOK. Everything that touches the
# real filesystem (/proc/mounts, mkdir, df) is overridden below.

use strict;
use warnings;

use FindBin qw($Bin);
use lib "$Bin/lib", "$Bin/../backend";

use Test::More;
use JSON ();

use PVE::Tools;
use PVE::NasMount;

my $FSTAB = '/etc/fstab';
my $CFG   = '/etc/pve/priv/nas-mounts.json';
my $STATE = '/run/pve-nas/state.json';

my %MOUNTS;     # target => source (fake /proc/mounts)
my $MOUNT_FAIL; # target => error string, makes `mount` fail

# ---- fake environment -----------------------------------------------------

$PVE::Tools::FILES{$FSTAB} = <<'FSTAB';
# <file system> <mount point> <type> <options> <dump> <pass>
/dev/pve/root / ext4 errors=remount-ro 0 1
UUID=65D6-2F84 /boot/efi vfat defaults 0 1
/dev/pve/swap none swap sw 0 0
proc /proc proc defaults 0 0
11.11.11.9:/nas-nfs  /mnt/nas  nfs  vers=4.2,rw,soft,_netdev,nofail,timeo=15,retrans=2  0  0
11.11.11.9:/nvr  /mnt/nvr  nfs  vers=4.2,rw,soft,_netdev,nofail,timeo=15,retrans=2  0  0
FSTAB

$PVE::Tools::RUN_HOOK = sub {
    my ($cmd, %param) = @_;
    my ($prog, @args) = @$cmd;

    my $err = sub {
        my ($msg) = @_;
        $param{errfunc}->("$msg\n") if $param{errfunc};
        return 32;
    };

    if ($prog eq 'systemctl' && $args[0] eq 'daemon-reload') {
        return 0;
    }
    if ($prog eq 'findmnt' && $args[0] eq '--verify') {
        return 0;
    }
    if ($prog eq 'mount') {
        my $target = $args[-1];
        if ($MOUNT_FAIL && $MOUNT_FAIL->{$target}) {
            return $err->($MOUNT_FAIL->{$target});
        }
        my ($src) = grep { / \Q$target\E / } ();
        # look up configured source from the config under test
        my $cfg = eval { PVE::NasMount::load_config() };
        my ($def) = grep { $_->{target} eq $target } values %{ $cfg->{mounts} // {} };
        if (!$def) {
            return $err->("mount: $target: can't find in /etc/fstab.");
        }
        $MOUNTS{$target} = PVE::NasMount::source_string($def);
        return 0;
    }
    if ($prog eq 'umount') {
        my $target = $args[-1];
        if (($MOUNT_FAIL && $MOUNT_FAIL->{"umount:$target"})) {
            return $err->("umount: $target: target is busy.");
        }
        delete $MOUNTS{$target};
        return 0;
    }
    if ($prog eq 'df') {
        $param{outfunc}->("Filesystem 1-blocks Used Available Capacity Mounted on\n") if $param{outfunc};
        $param{outfunc}->("src 107374182400 21474836480 85899345920 20% /mnt/data\n") if $param{outfunc};
        return 0;
    }
    if ($prog eq 'pct' && $args[0] eq 'status') {
        $param{outfunc}->("status: running\n") if $param{outfunc};
        return 0;
    }
    return $err->("unexpected command: @$cmd");
};

# override functions that touch the real filesystem
{
    no warnings 'redefine';
    *PVE::NasMount::make_path       = sub { return 1 };
    *PVE::NasMount::ensure_target_dir = sub { return 1 };
    *PVE::NasMount::target_usage    = sub { return { size => 107374182400, used => 21474836480, avail => 85899345920 } };
    *PVE::NasMount::lxc_references  = sub { return [] };
    *PVE::NasMount::mounted_targets = sub {
        my %res;
        for my $t (keys %MOUNTS) {
            $res{$t} = { source => $MOUNTS{$t}, fstype => 'nfs4', options => 'rw,relatime' };
        }
        return \%res;
    };
}

sub calls_since {
    my ($n) = @_;
    return [ @PVE::Tools::CALLS[ $n .. $#PVE::Tools::CALLS ] ];
}

sub called_with {
    my ($calls, $re) = @_;
    return scalar(grep { join(' ', @$_) =~ $re } @$calls);
}

# ---- validation -----------------------------------------------------------

my $def = PVE::NasMount::normalize_mount('n1', {
    type    => 'nfs',
    server  => '11.11.11.9',
    export  => '/export/nas-nfs',
    target  => '/mnt/data',
});
is($def->{type}, 'nfs', 'normalize: type kept');
is($def->{options}, 'vers=4.2,rw,soft,timeo=15,retrans=2', 'normalize: default NFS options applied');
is($def->{enabled}, 1, 'normalize: enabled defaults to 1');
is($def->{netdev}, 1,  'normalize: netdev defaults to 1');
is($def->{nofail}, 1,  'normalize: nofail defaults to 1');
is($def->{automount}, 0, 'normalize: automount defaults to 0');
is_deeply($def->{retry}, { enabled => 1, interval => 30, max => 0 }, 'normalize: default retry policy');

ok(!eval { PVE::NasMount::normalize_mount('bad id', { server => 'a', export => '/x', target => '/mnt/x' }); },
    'reject: invalid id');
ok(!eval { PVE::NasMount::normalize_mount('n1', { server => 'a b', export => '/x', target => '/mnt/x' }); },
    'reject: server with space');
ok(!eval { PVE::NasMount::normalize_mount('n1', { server => '1.2.3.4', export => 'x', target => '/mnt/x' }); },
    'reject: NFS export without leading slash');
ok(!eval { PVE::NasMount::normalize_mount('n1', { server => '1.2.3.4', export => '/x', target => '/etc/pve' }); },
    'reject: target below blacklisted directory');
ok(!eval { PVE::NasMount::normalize_mount('n1', { server => '1.2.3.4', export => '/x', target => '/mnt/../etc' }); },
    'reject: target with ..');
ok(!eval { PVE::NasMount::normalize_mount('n1', { server => '1.2.3.4', export => '/x', target => '/mnt/x', options => 'rw,a=1;rm -rf /' }); },
    'reject: option injection');
ok(!eval { PVE::NasMount::normalize_mount('n1', { server => '1.2.3.4', export => '/x', target => '/mnt/x', options => 'rw,credentials=/etc/shadow' }); },
    'reject: options managed by the plugin');

my $cdef = PVE::NasMount::normalize_mount('smb1', {
    type     => 'cifs',
    server   => '11.11.11.9',
    share    => 'docs',
    target   => '/mnt/docs',
    username => 'alice',
    password => 's3cret',
});
is($cdef->{share}, 'docs', 'normalize cifs: share');
is($cdef->{options}, 'vers=3.1.1,iocharset=utf8,file_mode=0777,dir_mode=0777,soft', 'normalize cifs: default options');
ok(!eval { PVE::NasMount::normalize_mount('smb1', { type => 'cifs', server => 'h', share => 'a b', target => '/mnt/a' }); },
    'reject: SMB share with space');

my $kept = PVE::NasMount::normalize_mount(
    'smb1',
    { type => 'cifs', server => '11.11.11.9', share => 'docs', target => '/mnt/docs', username => 'alice', password => '' },
    $cdef,
);
is($kept->{password}, 's3cret', 'cifs: empty password keeps the stored one');

# ---- fstab rendering ------------------------------------------------------

my $cfg = {
    version => 1,
    mounts  => {
        nas => {
            type => 'nfs', server => '11.11.11.9', export => '/export/nas-nfs', target => '/mnt/data',
            options => 'vers=4.2,rw,soft,timeo=15,retrans=2',
            enabled => 1, netdev => 1, nofail => 1, automount => 0,
            retry => { enabled => 1, interval => 30, max => 0 },
        },
        smb1 => {
            %$cdef,
            enabled => 0,
        },
    },
};

my $rendered = PVE::NasMount::render_fstab($cfg);
like($rendered, qr{^# >>> pve-nas-plugin: nas >>>\n11\.11\.11\.9:/export/nas-nfs /mnt/data nfs vers=4\.2,rw,soft,timeo=15,retrans=2,_netdev,nofail 0 0\n# <<< pve-nas-plugin$}m,
    'render: managed block + options order');
unlike($rendered, qr{smb1}, 'render: disabled mount has no fstab block');
like($rendered, qr{^11\.11\.11\.9:/nas-nfs  /mnt/nas  nfs  vers=4\.2,rw,soft,_netdev,nofail,timeo=15,retrans=2  0  0$}m,
    'render: unrelated fstab lines untouched');

my $conflict = { version => 1, mounts => { cl => { %{ $cfg->{mounts}{nas} }, target => '/mnt/nas' } } };
ok(!eval { PVE::NasMount::render_fstab($conflict) }, 'render: unmanaged entry on same target is rejected');
like($@, qr{/mnt/nas}, 'render: conflict error names the target');

my $auto = PVE::NasMount::render_fstab({
    version => 1,
    mounts => { a => { %{ $cfg->{mounts}{nas} }, automount => 1, nofail => 0 } },
});
my ($auto_line) = $auto =~ /# >>> pve-nas-plugin: a >>>\n(.*)\n/;
like($auto_line, qr{x-systemd\.automount}, 'render: automount option');
unlike($auto_line, qr{nofail}, 'render: nofail can be disabled');

# ---- create / mount / list ------------------------------------------------

ok(!-e $PVE::Tools::FILES{$CFG}, 'fresh state: no config yet');

my $r = PVE::NasMount::update_mount('nas', {
    type    => 'nfs',
    server  => '11.11.11.9',
    export  => '/export/nas-nfs',
    target  => '/mnt/data',
    options => 'vers=4.2,rw,soft,timeo=15,retrans=2',
});
is($r->{created}, 1, 'create: created flag');
is($r->{mounted}, 1, 'create: mounted');
ok(!defined $r->{warning}, 'create: no warning: ' . ($r->{warning} // ''));
is($MOUNTS{'/mnt/data'}, '11.11.11.9:/export/nas-nfs', 'create: mount used the new source');

like($PVE::Tools::FILES{$FSTAB}, qr{# >>> pve-nas-plugin: nas >>>}, 'create: fstab block written');
like($PVE::Tools::FILES{$FSTAB}, qr{^11\.11\.11\.9:/nas-nfs  /mnt/nas  nfs}m, 'create: pre-existing entries kept');
ok(exists $PVE::Tools::FILES{$CFG}, 'create: config file written');
my $calls = calls_since(0);
ok(called_with($calls, qr/^findmnt --verify --tab-file/), 'create: findmnt --verify ran');
ok(called_with($calls, qr/^systemctl daemon-reload$/), 'create: daemon-reload ran');
ok(called_with($calls, qr/^mount \/mnt\/data$/), 'create: mount ran');

# idempotent second apply -> no fstab rewrite
my $call0 = scalar(@PVE::Tools::CALLS);
PVE::NasMount::apply_all();
my $calls2 = calls_since($call0);
ok(!called_with($calls2, qr/^findmnt --verify/), 'apply: unchanged fstab is not rewritten');

my $list = PVE::NasMount::list_mounts();
is(scalar(@$list), 1, 'list: one entry');
my $item = $list->[0];
is($item->{id}, 'nas', 'list: id');
is($item->{mounted}, 1, 'list: mounted');
is($item->{source}, '11.11.11.9:/export/nas-nfs', 'list: source');
is($item->{source_matches}, 1, 'list: source matches');
is($item->{used}, 21474836480, 'list: usage reported');
ok(!exists $item->{password}, 'list: password never returned');

# ---- update: change export path -> remount ---------------------------------

$r = PVE::NasMount::update_mount('nas', { export => '/export/nas-nfs2' });
is($r->{mounted}, 1, 'update export: remounted');
ok(!defined $r->{warning}, 'update export: no warning');
is($MOUNTS{'/mnt/data'}, '11.11.11.9:/export/nas-nfs2', 'update export: new source active');
like($PVE::Tools::FILES{$CFG}, qr{/export/nas-nfs2}, 'update export: config saved');
unlike($PVE::Tools::FILES{$FSTAB}, qr{/export/nas-nfs(n2)?\s+/m}, 'update export: fstab uses new path');

# ---- update failure surfaces as warning, not as an exception ---------------

$MOUNT_FAIL = { '/mnt/data' => 'mount: access denied by server' };
$r = PVE::NasMount::update_mount('nas', { export => '/export/nope' });
ok(defined $r->{warning}, 'update failing mount: warning returned');
like($r->{warning}, qr{access denied}, 'update failing mount: stderr preserved');
is($r->{mounted}, 0, 'update failing mount: reported as not mounted');
$MOUNT_FAIL = undef;
$r = PVE::NasMount::update_mount('nas', { export => '/export/nas-nfs2' });
is($r->{mounted}, 1, 'update back: mounted again');

# ---- unmount pauses auto retry ---------------------------------------------

my $u = PVE::NasMount::unmount_mount('nas');
is($u->{changed}, 1, 'unmount: changed');
ok(!exists $MOUNTS{'/mnt/data'}, 'unmount: gone from mount table');
my $state = JSON::decode_json($PVE::Tools::FILES{$STATE});
is($state->{nas}{paused}, 1, 'unmount: retry paused');
my $log = PVE::NasMount::reconcile();
is(scalar(@$log), 0, 'reconcile: paused mount is not retried');

my $m = PVE::NasMount::mount_mount('nas');
is($m->{mounted}, 1, 'mount: re-mounted manually');
$state = JSON::decode_json($PVE::Tools::FILES{$STATE});
ok(!$state->{nas}, 'mount: pause cleared');

# ---- reconcile retry + backoff + give up -----------------------------------

$MOUNTS{'/mnt/data'} = '11.11.11.9:/export/nas-nfs2';
# simulate a mount that cannot be reached
$MOUNT_FAIL = { '/mnt/slow' => 'mount: Connection timed out' };
$r = PVE::NasMount::update_mount('slow', {
    type   => 'nfs',
    server => '11.11.11.9',
    export => '/export/slow',
    target => '/mnt/slow',
    retry_enabled  => 1,
    retry_interval => 10,
    retry_max      => 2,
});
is($r->{mounted}, 0, 'slow: created but not mounted immediately');
ok(defined $r->{warning}, 'slow: warning present');

$log = PVE::NasMount::reconcile();
is(scalar(@$log), 1, 'reconcile: one attempt logged');
like($log->[0], qr{slow: mount \/mnt\/slow failed.*attempt 1, next retry in 10s}, 'reconcile: first attempt, 10s backoff');
is(scalar(@{ PVE::NasMount::reconcile() }), 0, 'reconcile: backs off before next attempt');

$state = JSON::decode_json($PVE::Tools::FILES{$STATE});
$state->{slow}{next} = 0;
$PVE::Tools::FILES{$STATE} = JSON->new->encode($state);
$log = PVE::NasMount::reconcile();
like($log->[0], qr{giving up after 2 attempts}, 'reconcile: gives up after retry_max');
is(scalar(@{ PVE::NasMount::reconcile() }), 0, 'reconcile: no more attempts after giving up');

$MOUNT_FAIL = undef;
$r = PVE::NasMount::update_mount('slow', { retry_max => 5 });
is($r->{mounted}, 1, 'slow: update clears gaveup state and mounts');

# ---- delete -----------------------------------------------------------------

$u = PVE::NasMount::unmount_mount('slow');
{
    my $orig = \&PVE::NasMount::lxc_references;
    no warnings 'redefine';
    *PVE::NasMount::lxc_references = sub { return [ { vmid => 106, mp => 'mp0', status => 'running' } ] };
    ok(!eval { PVE::NasMount::delete_mount('slow') }, 'delete: refused while referenced by a container');
    like($@, qr{CT 106}, 'delete: error mentions the container');
    *PVE::NasMount::lxc_references = $orig;
}
$m = PVE::NasMount::mount_mount('slow');
ok(!eval { PVE::NasMount::delete_mount('slow') }, 'delete: refused while mounted');
like($@, qr{仍处于挂载状态}, 'delete: asks to unmount first');
PVE::NasMount::unmount_mount('slow');
my $d = PVE::NasMount::delete_mount('slow');
is($d->{deleted}, 1, 'delete: deleted');
unlike($PVE::Tools::FILES{$CFG}, qr/"slow"/, 'delete: removed from config');
unlike($PVE::Tools::FILES{$FSTAB}, qr{/mnt/slow}, 'delete: block removed from fstab');

# ---- SMB -------------------------------------------------------------------

$r = PVE::NasMount::update_mount('smb-doc', {
    type     => 'cifs',
    server   => '11.11.11.9',
    share    => 'doc',
    target   => '/mnt/doc',
    username => 'alice',
    password => 's3cret',
});
is($r->{mounted}, 1, 'cifs: created and mounted');
my $cred = $PVE::Tools::FILES{'/etc/nas-credentials/smb-doc.cred'} // '';
like($cred, qr/^username = alice$/m, 'cifs: credential file has username');
like($cred, qr/^password = s3cret$/m, 'cifs: credential file has password');
like($PVE::Tools::FILES{$FSTAB}, qr{^//11\.11\.11\.9/doc /mnt/doc cifs credentials=/etc/nas-credentials/smb-doc\.cred,vers=3\.1\.1}m,
    'cifs: fstab line uses credentials file');

$r = PVE::NasMount::update_mount('smb-doc', { password => '', comment => 'docs share' });
my $saved = JSON::decode_json($PVE::Tools::FILES{$CFG});
is($saved->{mounts}{'smb-doc'}{password}, 's3cret', 'cifs: empty password in update keeps stored secret');
is($saved->{mounts}{'smb-doc'}{comment}, 'docs share', 'cifs: comment stored');
ok(!exists $saved->{mounts}{nas}{password}, 'nfs: no credentials stored');

# switching type to nfs drops the credential file
PVE::NasMount::unmount_mount('smb-doc');
$r = PVE::NasMount::update_mount('smb-doc', { type => 'nfs', export => '/export/doc' });
my $saved2 = JSON::decode_json($PVE::Tools::FILES{$CFG});
ok(!exists $saved2->{mounts}{'smb-doc'}{password}, 'type switch: password dropped from config');
unlike($PVE::Tools::FILES{$FSTAB}, qr{/mnt/doc cifs}, 'type switch: fstab entry rewritten as nfs');

PVE::NasMount::unmount_mount('smb-doc');
PVE::NasMount::delete_mount('smb-doc');

done_testing();
