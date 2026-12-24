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
use utf8;

use FindBin qw($Bin);
use lib "$Bin/lib", "$Bin/../backend";

use Test::More;
use JSON ();

use PVE::Tools;
use PVE::NasMount;
use PVE::NasMount::LXC;
use PVE::NasMount::PVEStorage;
use PVE::NasMount::QEMU;
use PVE::LXC::Config;

my $FSTAB = '/etc/fstab';
my $CFG   = '/etc/pve/priv/nas-mounts.json';
my $STATE = '/run/pve-nas/state.json';

my %MOUNTS;     # target => source (fake /proc/mounts)
my $MOUNT_FAIL; # target => error string, makes `mount` fail
my %NFS_PROBE;  # "vers export" => probe result; default { ok => 1 }
my @NFS_PROBE_CALLS;
my %MOUNT_HEALTH; # target => 0 simulates a stale mount; default healthy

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
            my $f = $MOUNT_FAIL->{$target};
            if (ref($f) eq 'CODE') {
                my $msg = $f->();
                return $err->($msg) if defined $msg;
            } else {
                return $err->($f);
            }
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
    *PVE::NasMount::probe_nfs_mount = sub {
        my ($server, $export, $vers) = @_;
        my $k = "$vers $export";
        push @NFS_PROBE_CALLS, $k;
        return exists $NFS_PROBE{$k} ? { %{ $NFS_PROBE{$k} } } : { ok => 1 };
    };
    *PVE::NasMount::check_mount_health = sub {
        my ($target) = @_;
        return { ok => 0, error => 'Stale file handle' }
            if exists $MOUNT_HEALTH{$target} && !$MOUNT_HEALTH{$target};
        return { ok => 1 };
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
is(PVE::NasMount::normalize_mount('n2', { type => 'nfs', server => '11.11.11.9', export => '/nvr', target => '/mnt/n2', options => '' })->{options},
    'vers=4.2,rw,soft,timeo=15,retrans=2', 'normalize: empty NFS options fall back to safe defaults (soft)');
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
is(PVE::NasMount::normalize_mount('smb2', { type => 'cifs', server => '11.11.11.9', share => 'docs', target => '/mnt/docs', username => 'alice', password => 'x', options => '' })->{options},
    'vers=3.1.1,iocharset=utf8,file_mode=0777,dir_mode=0777,soft', 'normalize cifs: empty options fall back to safe defaults (soft)');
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
ok(called_with($calls, qr/^findmnt --verify --verbose --tab-file/), 'create: findmnt --verify ran');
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
like($cred, qr/^username=alice$/m, 'cifs: credential file has username');
like($cred, qr/^password=s3cret$/m, 'cifs: credential file has password');
like($cred, qr/^password=\S+$/m, 'cifs: credential file uses key=value without spaces');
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
# ---- cifs: anonymous guest and empty password ---------------------------------

$r = PVE::NasMount::update_mount('smb-guest', {
    type   => 'cifs',
    server => '11.11.11.9',
    share  => 'isos',
    target => '/mnt/isos',
});
is($r->{mounted}, 1, 'cifs guest: mounted');
like(
    $PVE::Tools::FILES{$FSTAB},
    qr{^//11\.11\.11\.9/isos /mnt/isos cifs guest,vers=3\.1\.1}m,
    'cifs guest: uses guest option instead of a credential file',
);
ok(!exists $PVE::Tools::FILES{'/etc/nas-credentials/smb-guest.cred'}, 'cifs guest: no credential file written');
PVE::NasMount::unmount_mount('smb-guest');
PVE::NasMount::delete_mount('smb-guest');

$r = PVE::NasMount::update_mount('smb-nopw', {
    type     => 'cifs',
    server   => '11.11.11.9',
    share    => 'isos',
    target   => '/mnt/isos2',
    username => 'guest',
});
is($r->{mounted}, 1, 'cifs without password: mounted');
is(
    $PVE::Tools::FILES{'/etc/nas-credentials/smb-nopw.cred'},
    "username=guest\npassword=\n",
    'cifs without password: empty password line written (avoids prompting)',
);
PVE::NasMount::unmount_mount('smb-nopw');
PVE::NasMount::delete_mount('smb-nopw');


# ===========================================================================
# M2: LXC bind mount points
# ===========================================================================

{
    no warnings 'redefine';
    *PVE::NasMount::LXC::source_exists = sub { return 1 };
    *PVE::NasMount::LXC::make_path = sub { return 1 };
    *PVE::NasMount::LXC::remove_file   = sub {
        my ($f) = @_;
        delete $PVE::Tools::FILES{$f};
        return 1;
    };
}

$PVE::LXC::Config::CONFIGS{106} = {
    hostname => 'Docker',
    rootfs   => 'local-lvm:vm-106-disk-1,size=40G',
    mp0      => '/mnt/data,mp=/mnt/data',
    mp1      => '/mnt/nvr,mp=/mnt/nvr',
    dev0     => '/dev/dri/card1,mode=0777',
};

my $DROPIN = '/etc/systemd/system/pve-container@106.service.d/nas-mounts.conf';

my $lm = PVE::NasMount::LXC::list_mountpoints(106);
is($lm->{vmid}, 106, 'lxc list: vmid');
is($lm->{status}, 'running', 'lxc list: container status');
is(scalar(@{ $lm->{mountpoints} }), 2, 'lxc list: only mpN entries listed (dev0 ignored)');
my ($m0, $m1) = @{ $lm->{mountpoints} };
is($m0->{mp}, 'mp0', 'lxc list: mp key');
is($m0->{source}, '/mnt/data', 'lxc list: source parsed');
is($m0->{target}, '/mnt/data', 'lxc list: target parsed');
is($m0->{type}, 'bind', 'lxc list: bind type');
is($m0->{managed}, 1, 'lxc list: managed mount recognised');
is($m0->{managed_id}, 'nas', 'lxc list: managed id matched');
is($m0->{source_mounted}, 1, 'lxc list: source reported mounted');
is($m1->{managed}, 0, 'lxc list: foreign bind not managed');
is($m1->{source_mounted}, 0, 'lxc list: foreign bind not mounted');

# add from managed id with automatic mp number
my $ar = PVE::NasMount::LXC::set_mountpoint(106, { id => 'nas', target => '/data' });
is($ar->{mp}, 'mp2', 'lxc add: auto picks lowest free mp');
is($ar->{source}, '/mnt/data', 'lxc add: source taken from managed mount');
is($ar->{target}, '/data', 'lxc add: container path');
is($ar->{created}, 1, 'lxc add: created flag');
is($ar->{restart_required}, 1, 'lxc add: running container must be restarted');
is($ar->{dropin_changed}, 1, 'lxc add: drop-in changed');
is($PVE::LXC::Config::CONFIGS{106}{mp2}, '/mnt/data,mp=/data', 'lxc add: mp2 string written');
like(
    $PVE::Tools::FILES{$DROPIN} // '',
    qr{^\[Unit\]\nRequiresMountsFor=/mnt/data\n$},
    'lxc add: RequiresMountsFor drop-in written',
);

# duplicate bind rejected
ok(!eval { PVE::NasMount::LXC::set_mountpoint(106, { id => 'nas' }); }, 'lxc add: duplicate bind rejected');
like($@, qr{已经以 mp0 挂载}, 'lxc add: duplicate error names the existing mp');

# manual source, explicit mp, read-only
my $br = PVE::NasMount::LXC::set_mountpoint(
    106,
    { source => '/mnt/data/sub', target => '/sub', mp => 'mp5', ro => 1 },
);
is($br->{mp}, 'mp5', 'lxc add manual: explicit mp kept');
is($PVE::LXC::Config::CONFIGS{106}{mp5}, '/mnt/data/sub,mp=/sub,ro=1', 'lxc add manual: ro=1 written');
ok(defined $br->{warning}, 'lxc add manual: warning for source that is not a mount point');
like(
    $PVE::Tools::FILES{$DROPIN} // '',
    qr{RequiresMountsFor=/mnt/data /mnt/data/sub},
    'lxc add manual: drop-in lists both host paths',
);

# replace an existing mp
my $ur = PVE::NasMount::LXC::set_mountpoint(106, { mp => 'mp2', id => 'nas', target => '/data2', ro => 1 });
is($ur->{created}, 0, 'lxc edit: not created');
is($ur->{replaced}, 1, 'lxc edit: replaced flag');
is($PVE::LXC::Config::CONFIGS{106}{mp2}, '/mnt/data,mp=/data2,ro=1', 'lxc edit: value updated');

# volume mount points are listed but never treated as bind
$PVE::LXC::Config::CONFIGS{106}{mp9} = 'local-lvm:vm-106-disk-2,mp=/srv,size=8G';
$lm = PVE::NasMount::LXC::list_mountpoints(106);
my ($m9) = grep { $_->{mp} eq 'mp9' } @{ $lm->{mountpoints} };
is($m9->{type}, 'volume', 'lxc list: volume type');
is($m9->{target}, '/srv', 'lxc list: volume target');
is($m9->{managed}, 0, 'lxc list: volume never managed');
is($m9->{source}, 'local-lvm:vm-106-disk-2', 'lxc list: volume source');
delete $PVE::LXC::Config::CONFIGS{106}{mp9};

# delete one mount point
my $dr = PVE::NasMount::LXC::delete_mountpoint(106, 'mp5');
is($dr->{deleted}, 1, 'lxc del: deleted');
is($dr->{restart_required}, 1, 'lxc del: restart required on running container');
ok(!exists $PVE::LXC::Config::CONFIGS{106}{mp5}, 'lxc del: key removed from config');
unlike($PVE::Tools::FILES{$DROPIN} // '', qr{/mnt/data/sub}, 'lxc del: drop-in updated');

# deleting the last managed bind removes the drop-in entirely
PVE::NasMount::LXC::delete_mountpoint(106, 'mp0');
PVE::NasMount::LXC::delete_mountpoint(106, 'mp2');
ok(!exists $PVE::Tools::FILES{$DROPIN}, 'lxc del: drop-in removed when no managed bind is left');

# validation
ok(!eval { PVE::NasMount::LXC::set_mountpoint(106, {}); }, 'lxc add: source or id required');
ok(!eval { PVE::NasMount::LXC::set_mountpoint(106, { source => '/mnt/data', target => 'rel' }); },
    'lxc add: relative container path rejected');
ok(!eval { PVE::NasMount::LXC::set_mountpoint(106, { source => 'relative/path' }); },
    'lxc add: relative source rejected');
ok(!eval { PVE::NasMount::LXC::set_mountpoint(106, { source => '/mnt/data', mp => 'mp999' }); },
    'lxc add: out of range mp rejected');
ok(!eval { PVE::NasMount::LXC::set_mountpoint(106, { id => 'nosuch' }); },
    'lxc add: unknown managed id rejected');
ok(!eval { PVE::NasMount::LXC::delete_mountpoint(106, 'mp7'); }, 'lxc del: missing mp rejected');
ok(!eval { PVE::NasMount::LXC::list_mountpoints(999); }, 'lxc list: unknown container rejected');
ok(!eval { PVE::NasMount::LXC::set_mountpoint(50, { source => '/mnt/data' }); }, 'lxc add: invalid vmid rejected');


# ===========================================================================
# M5: register mounts as PVE storage (in-memory storage.cfg fake)
# ===========================================================================

my %PVE_STORAGES;
{
    no warnings 'redefine';
    *PVE::NasMount::PVEStorage::storage_load = sub {
        return { ids => { %PVE_STORAGES } };
    };
    *PVE::NasMount::PVEStorage::storage_write = sub {
        my ($cfg) = @_;
        %PVE_STORAGES = %{ $cfg->{ids} };
        return 1;
    };
    *PVE::NasMount::PVEStorage::storage_lock = sub {
        my ($code) = @_;
        return $code->();
    };
    *PVE::NasMount::PVEStorage::storage_validate = sub {
        my ($sid, $scfg) = @_;
        die "invalid storage id\n" if $sid !~ /^[a-z][a-z0-9_.-]{0,48}[a-z0-9]$/;
        die "invalid path\n" if !defined($scfg->{path}) || $scfg->{path} !~ m{^/};
        die "invalid content\n" if ($scfg->{content} // '') =~ /bogus/;
        my %content = map { $_ => 1 } grep { length } split(/,/, $scfg->{content} // '');
        return {
            type => 'dir',
            path => $scfg->{path},
            content => \%content,
            shared => $scfg->{shared} ? 1 : 0,
            'is_mountpoint' => $scfg->{'is_mountpoint'},
        };
    };
}

my $sr = PVE::NasMount::update_mount(
    'nas-store',
    {
        type            => 'nfs',
        server          => '10.10.10.8',
        export          => '/export/nas',
        target          => '/mnt/nas-store',
        pve_storage     => 1,
        storage_id      => 'nas-store',
        storage_content => 'backup,iso',
        storage_shared  => 0,
    },
);
ok(exists $PVE_STORAGES{'nas-store'}, 'storage: entry created in storage.cfg');
is($PVE_STORAGES{'nas-store'}{type}, 'dir', 'storage: registered as dir storage');
is($PVE_STORAGES{'nas-store'}{path}, '/mnt/nas-store', 'storage: path is the mount target');
is_deeply(
    [ sort keys %{ $PVE_STORAGES{'nas-store'}{content} } ],
    [ 'backup', 'iso' ],
    'storage: content types stored',
);
is($PVE_STORAGES{'nas-store'}{shared}, 0, 'storage: not shared by default');
is($sr->{storage_id}, 'nas-store', 'storage: update result reports storage id');
my ($sitem) = grep { $_->{id} eq 'nas-store' } @{ PVE::NasMount::list_mounts() };
is($sitem->{pve_storage}, 1, 'storage: list shows pve_storage flag');
is($sitem->{storage_id}, 'nas-store', 'storage: list shows storage id');

# default storage ID = mount ID, default content
my $sr2 = PVE::NasMount::update_mount(
    'smb-store',
    {
        type        => 'cifs',
        server      => '10.10.10.9',
        share       => 'share1',
        username    => 'u',
        password    => 'p',
        target      => '/mnt/smb-store',
        pve_storage => 1,
    },
);
ok(exists $PVE_STORAGES{'smb-store'}, 'storage: default storage id equals mount id');
is(
    join(',', sort keys %{ $PVE_STORAGES{'smb-store'}{content} }),
    'backup,import,iso,vztmpl',
    'storage: default content backup,iso,vztmpl,import',
);
is($PVE_STORAGES{'smb-store'}{path}, '/mnt/smb-store', 'storage: second mount gets its own storage');

# independent hosts / multiple mounts are supported side by side
my ($smitem) = grep { $_->{id} eq 'smb-store' } @{ PVE::NasMount::list_mounts() };
isnt($sitem->{server}, $smitem->{server}, 'storage: different servers supported for multiple mounts');

# shared flag and content update
PVE::NasMount::update_mount('nas-store', { storage_shared => 1 });
is($PVE_STORAGES{'nas-store'}{shared}, 1, 'storage: shared flag updated');
PVE::NasMount::update_mount('nas-store', { storage_content => 'backup,iso,vztmpl,snippets' });
is_deeply(
    [ sort keys %{ $PVE_STORAGES{'nas-store'}{content} } ],
    [ 'backup', 'iso', 'snippets', 'vztmpl' ],
    'storage: content updated',
);

# target change moves the storage entry along
PVE::NasMount::update_mount('nas-store', { target => '/mnt/nas-store2' });
is($PVE_STORAGES{'nas-store'}{path}, '/mnt/nas-store2', 'storage: path follows target change');

# renaming the storage id removes the old entry and creates the new one
PVE::NasMount::update_mount('nas-store', { storage_id => 'nas-store-b' });
ok(!exists $PVE_STORAGES{'nas-store'}, 'storage: old id removed on rename');
ok(exists $PVE_STORAGES{'nas-store-b'}, 'storage: new id created on rename');
is($PVE_STORAGES{'nas-store-b'}{path}, '/mnt/nas-store2', 'storage: renamed entry keeps path');

# conflict with a storage that points somewhere else -> warning, foreign entry untouched
$PVE_STORAGES{taken} = {
    type => 'dir',
    path => '/mnt/other',
    content => { backup => 1 },
    shared => 0,
    'is_mountpoint' => '1',
};
my $cr = PVE::NasMount::update_mount('nas-store', { storage_id => 'taken' });
ok(defined $cr->{warning}, 'storage: conflicting storage id reported as warning');
like($cr->{warning}, qr/冲突|已存在/, 'storage: conflict warning explains the problem');
is($PVE_STORAGES{taken}{path}, '/mnt/other', 'storage: conflicting foreign storage left untouched');
ok(exists $PVE_STORAGES{'nas-store-b'}, 'storage: previous storage kept when rename fails');

# restore a valid storage id after the failed rename
my $rr = PVE::NasMount::update_mount('nas-store', { storage_id => 'nas-store-b' });
is($PVE_STORAGES{'nas-store-b'}{path}, '/mnt/nas-store2', 'storage: restore valid storage id after conflict');
ok(defined $rr->{warning}, 'storage: skipped manual storage reported on rename away');

# disabling removes the managed entry but never a storage that was edited by hand
my $sdr = PVE::NasMount::update_mount('nas-store', { pve_storage => 0 });
ok(!exists $PVE_STORAGES{'nas-store-b'}, 'storage: entry removed when pve_storage disabled');
ok(!defined $sdr->{warning}, 'storage: clean disable has no warning');
ok(exists $PVE_STORAGES{taken}, 'storage: foreign/manual storage kept on disable');
is($PVE_STORAGES{taken}{path}, '/mnt/other', 'storage: manual storage content untouched');
my ($ditem) = grep { $_->{id} eq 'nas-store' } @{ PVE::NasMount::list_mounts() };
is($ditem->{pve_storage}, 0, 'storage: mount flag cleared after disable');

# deleting a mount removes its PVE storage entry
PVE::NasMount::unmount_mount('smb-store');
PVE::NasMount::delete_mount('smb-store');
ok(!exists $PVE_STORAGES{'smb-store'}, 'storage: entry removed together with the mount');

# validation errors
ok(
    !eval {
        PVE::NasMount::update_mount(
            'bad-store',
            {
                type => 'nfs', server => '10.10.10.8', export => '/x', target => '/mnt/bad',
                pve_storage => 1, storage_id => 'Bad ID!',
            },
        );
    },
    'storage: invalid storage id rejected',
);
ok(
    !eval {
        PVE::NasMount::update_mount(
            'bad-store',
            {
                type => 'nfs', server => '10.10.10.8', export => '/x', target => '/mnt/bad',
                pve_storage => 1, storage_content => 'backup,bogus',
            },
        );
    },
    'storage: invalid content type rejected',
);
ok(!exists $PVE_STORAGES{'bad-store'}, 'storage: rejected definition not registered');

# custom storage directory (for example /mnt/nas/pve) below the mount target
my $psr = PVE::NasMount::update_mount(
    'path-store',
    {
        type            => 'nfs',
        server          => '10.10.10.8',
        export          => '/data',
        target          => '/mnt/path-store',
        pve_storage     => 1,
        storage_content => 'backup',
        storage_path    => '/mnt/path-store/pve/',
    },
);
is($PVE_STORAGES{'path-store'}{path}, '/mnt/path-store/pve', 'storage path: custom path normalized');
is(
    $PVE_STORAGES{'path-store'}{'is_mountpoint'},
    '/mnt/path-store',
    'storage path: gated on mount target when storage uses a subdirectory',
);
my ($pitem) = grep { $_->{id} eq 'path-store' } @{ PVE::NasMount::list_mounts() };
is($pitem->{storage_path}, '/mnt/path-store/pve', 'storage path: list exposes custom storage_path');

# a path equal to the mount target is treated as "follow the mount directory"
PVE::NasMount::update_mount('path-store', { storage_path => '/mnt/path-store' });
is($PVE_STORAGES{'path-store'}{path}, '/mnt/path-store', 'storage path: equal to target follows target');
is($PVE_STORAGES{'path-store'}{'is_mountpoint'}, 1, 'storage path: follow target keeps boolean is_mountpoint');
($pitem) = grep { $_->{id} eq 'path-store' } @{ PVE::NasMount::list_mounts() };
ok(!defined($pitem->{storage_path}) || !length($pitem->{storage_path}), 'storage path: follow target stores no override');

# paths outside the mount target are rejected
ok(!eval { PVE::NasMount::update_mount('path-store', { storage_path => '/mnt/other/pve' }); },
    'storage path: outside mount target rejected');
like($@, qr/必须位于挂载目录/, 'storage path: outside error explains the requirement');
ok(!eval { PVE::NasMount::update_mount('path-store', { storage_path => '/mnt/path-store/../etc' }); },
    'storage path: .. rejected');
ok(!eval { PVE::NasMount::update_mount('path-store', { storage_path => 'relative/dir' }); },
    'storage path: relative path rejected');

# clearing the override returns to following the mount target
PVE::NasMount::update_mount('path-store', { storage_path => '/mnt/path-store/backup' });
is($PVE_STORAGES{'path-store'}{path}, '/mnt/path-store/backup', 'storage path: override updated');
PVE::NasMount::update_mount('path-store', { storage_path => '' });
is($PVE_STORAGES{'path-store'}{path}, '/mnt/path-store', 'storage path: cleared override follows target');
is($PVE_STORAGES{'path-store'}{'is_mountpoint'}, 1, 'storage path: cleared override restores is_mountpoint=1');

# moving the mount target requires moving a custom storage directory too
PVE::NasMount::update_mount('path-store', { storage_path => '/mnt/path-store/pve' });
ok(!eval { PVE::NasMount::update_mount('path-store', { target => '/mnt/path-store2' }); },
    'storage path: target change leaving custom path behind rejected');
like($@, qr/必须位于挂载目录/, 'storage path: target change error mentions mount directory');
PVE::NasMount::update_mount('path-store', { pve_storage => 0 });
ok(!exists $PVE_STORAGES{'path-store'}, 'storage path: disabling storage removes entry');
PVE::NasMount::unmount_mount('path-store');
PVE::NasMount::delete_mount('path-store');

# ---- NFS auto-detection: normal NFS and OMV/mergerfs exports --------------

@NFS_PROBE_CALLS = ();
%NFS_PROBE = (
    '4.2 /export/nvr' => { ok => 0, fatal => 0, error => 'mount.nfs: No such file or directory' },
    '4.2 /nvr'        => { ok => 1 },
);
my $adr = PVE::NasMount::update_mount(
    'nvr-auto',
    {
        type    => 'nfs',
        server  => '11.11.11.9',
        export  => '/export/nvr',
        target  => '/mnt/nvr-auto',
        options => 'vers=4.2,rw,soft,timeo=15,retrans=2',
    },
);
ok($adr->{mounted}, 'nfs auto: mounted after detecting v4 export path');
like($adr->{warning}, qr/已自动识别 NFS.*\/nvr.*NFS 4\.2/, 'nfs auto: warning explains detection');
is_deeply(\@NFS_PROBE_CALLS, [ '4.2 /export/nvr', '4.2 /nvr' ],
    'nfs auto: configured pair probed before v4 path variant');
my ($aitem) = grep { $_->{id} eq 'nvr-auto' } @{ PVE::NasMount::list_mounts() };
is($aitem->{export}, '/nvr', 'nfs auto: export updated to working path');
is($aitem->{options}, 'vers=4.2,rw,soft,timeo=15,retrans=2', 'nfs auto: NFS version kept');
is($MOUNTS{'/mnt/nvr-auto'}, '11.11.11.9:/nvr', 'nfs auto: mounted with detected source');
like($PVE::Tools::FILES{$FSTAB}, qr{^11\.11\.11\.9:/nvr\s+/mnt/nvr-auto\s+nfs\s+vers=4\.2}m,
    'nfs auto: fstab updated with detected source');

# ordinary NFS export works as entered -> no change and no warning
@NFS_PROBE_CALLS = ();
%NFS_PROBE = ();
my $ord = PVE::NasMount::update_mount(
    'nfs-ord',
    {
        type    => 'nfs',
        server  => '11.11.11.9',
        export  => '/data',
        target  => '/mnt/nfs-ord',
        options => 'vers=4.2,rw,soft,timeo=15,retrans=2',
    },
);
ok(!defined $ord->{warning}, 'nfs auto: ordinary export saves without warning');
is_deeply(\@NFS_PROBE_CALLS, ['4.2 /data'], 'nfs auto: ordinary export probes configured pair only');

# auto protocol (no vers=) falls back to NFSv3 when only v3 works
@NFS_PROBE_CALLS = ();
%NFS_PROBE = (
    '4.2 /export/v3only' => { ok => 0, fatal => 0, error => 'No such file or directory' },
    '4.2 /v3only'        => { ok => 0, fatal => 0, error => 'No such file or directory' },
    '3 /export/v3only'   => { ok => 1 },
);
my $v3 = PVE::NasMount::update_mount(
    'nfs-v3',
    {
        type    => 'nfs',
        server  => '11.11.11.9',
        export  => '/export/v3only',
        target  => '/mnt/nfs-v3',
        options => 'rw,soft,timeo=15,retrans=2',
    },
);
like($v3->{warning}, qr/已自动识别 NFS.*\/export\/v3only.*NFS 3/, 'nfs auto: v3 fallback detected');
($aitem) = grep { $_->{id} eq 'nfs-v3' } @{ PVE::NasMount::list_mounts() };
is($aitem->{export}, '/export/v3only', 'nfs auto: v3 keeps original export path');
is($aitem->{options}, 'vers=3,rw,soft,timeo=15,retrans=2', 'nfs auto: options updated to vers=3');
is_deeply(
    \@NFS_PROBE_CALLS,
    [ '4.2 /export/v3only', '4.2 /v3only', '3 /export/v3only' ],
    'nfs auto: probes v4 paths then v3',
);

# unreachable server: fatal probe stops after the first candidate
@NFS_PROBE_CALLS = ();
%NFS_PROBE = ('4.2 /export/down' => { ok => 0, fatal => 1, error => 'Connection timed out' });
my $down = PVE::NasMount::resolve_nfs_mount('11.11.11.9', '/export/down', 'vers=4.2,rw,soft');
ok(!$down->{ok}, 'nfs auto: unreachable server reports failure');
like($down->{error}, qr/Connection timed out/, 'nfs auto: probe error preserved');
is_deeply(\@NFS_PROBE_CALLS, ['4.2 /export/down'], 'nfs auto: fatal probe stops probing early');

# all candidates missing
@NFS_PROBE_CALLS = ();
%NFS_PROBE = map { $_ => { ok => 0, fatal => 0, error => 'No such file or directory' } }
    ('4.2 /export/none', '4.2 /none', '3 /export/none', '3 /none');
my $none = PVE::NasMount::resolve_nfs_mount('11.11.11.9', '/export/none', 'vers=4.2,rw,soft');
ok(!$none->{ok}, 'nfs auto: all candidates failing reports failure');
like($none->{error}, qr/No such file or directory/, 'nfs auto: last error preserved');

# test connection reports detection without saving
@NFS_PROBE_CALLS = ();
%NFS_PROBE = (
    '4.2 /export/nvr' => { ok => 0, fatal => 0, error => 'No such file or directory' },
    '4.2 /nvr'        => { ok => 1 },
);
my $tc = PVE::NasMount::test_connection(
    {
        type    => 'nfs',
        server  => '11.11.11.9',
        export  => '/export/nvr',
        options => 'vers=4.2,rw,soft,timeo=15,retrans=2',
    },
);
is($tc->{ok}, 1, 'test: auto-detected NFS export ok');
like($tc->{message}, qr/已自动识别 NFS.*\/nvr/, 'test: message mentions auto-detected path');
is($tc->{detected}{export}, '/nvr', 'test: detected export returned');
is($tc->{detected}{options}, 'vers=4.2,rw,soft,timeo=15,retrans=2', 'test: detected options returned');

%NFS_PROBE = map { $_ => { ok => 0, fatal => 0, error => 'No such file or directory' } }
    ('4.2 /export/x', '4.2 /x', '3 /export/x', '3 /x');
$tc = PVE::NasMount::test_connection(
    { type => 'nfs', server => '11.11.11.9', export => '/export/x', options => 'vers=4.2,rw,soft' },
);
is($tc->{ok}, 0, 'test: unmountable NFS export reported as not ok');
like($tc->{message}, qr/无法挂载/, 'test: unmountable export message');

# mount fallback also heals an already saved broken NFS entry
%NFS_PROBE = (
    '4.2 /export/heal' => { ok => 0, fatal => 0, error => 'No such file or directory' },
    '4.2 /heal'        => { ok => 1 },
);
my $heal_cfg = {
    version => 1,
    mounts  => {
        heal => {
            type => 'nfs', server => '11.11.11.9', export => '/export/heal',
            target => '/mnt/heal', options => 'vers=4.2,rw,soft,timeo=15,retrans=2',
            enabled => 1, netdev => 1, nofail => 1, automount => 0,
            retry => { enabled => 1, interval => 30, max => 0 },
        },
    },
};
my $heal_failed = 0;
$MOUNT_FAIL = {
    '/mnt/heal' => sub {
        return undef if $heal_failed++;
        return 'mount.nfs: mounting 11.11.11.9:/export/heal failed, reason given by server: No such file or directory';
    },
};
my $heal_res = eval { PVE::NasMount::mount_mount('heal', $heal_cfg) };
is($@, '', 'mount fallback: no error');
ok($heal_res && $heal_res->{mounted}, 'mount fallback: mounted after detection');
is($heal_res->{detected}{export}, '/heal', 'mount fallback: detected export reported');
$MOUNT_FAIL = undef;
my ($hitem) = grep { $_->{id} eq 'heal' } @{ PVE::NasMount::list_mounts() };
is($hitem->{export}, '/heal', 'mount fallback: config persisted with detected export');
like($PVE::Tools::FILES{$FSTAB}, qr{^11\.11\.11\.9:/heal\s+/mnt/heal\s+nfs\s+vers=4\.2}m,
    'mount fallback: fstab persisted with detected source');

# cleanup auto-detection fixtures
%NFS_PROBE = ();
@NFS_PROBE_CALLS = ();
for my $id (qw(nvr-auto nfs-ord nfs-v3 heal)) {
    eval { PVE::NasMount::unmount_mount($id) };
    eval { PVE::NasMount::delete_mount($id) };
}

# ---- stale mounted filesystem recovery (ESTALE after NAS reboot) -----------
%MOUNT_HEALTH = ();
my $srec = PVE::NasMount::update_mount(
    'stale',
    {
        type    => 'nfs',
        server  => '11.11.11.9',
        export  => '/stale',
        target  => '/mnt/stale',
        options => 'vers=4.2,rw,soft,timeo=15,retrans=2',
    },
);
is($MOUNTS{'/mnt/stale'}, '11.11.11.9:/stale', 'stale: fixture mounted');
$MOUNT_HEALTH{'/mnt/stale'} = 0;
my $sc0 = scalar(@PVE::Tools::CALLS);
my $mm = eval { PVE::NasMount::mount_mount('stale') };
is($@, '', 'stale: mount_mount does not die');
ok($mm && $mm->{recovered}, 'stale: mount_mount recovers stale mount');
is($mm->{mounted}, 1, 'stale: mount_mount reports mounted');
like($mm->{message}, qr/失效挂载.*重新挂载/, 'stale: recovery message explains the action');
my $scalls = calls_since($sc0);
ok(called_with($scalls, qr{^umount /mnt/stale$}), 'stale: unmounted the stale mount');
ok(called_with($scalls, qr{^mount /mnt/stale$}), 'stale: mounted it again');
is($MOUNTS{'/mnt/stale'}, '11.11.11.9:/stale', 'stale: mounted source restored');

# reconcile timer repairs stale mounts on its own
$MOUNT_HEALTH{'/mnt/stale'} = 0;
my $slog = PVE::NasMount::reconcile();
is(scalar(@$slog), 1, 'stale reconcile: one log line');
like(
    $slog->[0],
    qr{^stale: 检测到失效挂载，已重新挂载 /mnt/stale},
    'stale reconcile: recovery logged',
);
is($MOUNTS{'/mnt/stale'}, '11.11.11.9:/stale', 'stale reconcile: mount restored');
delete $MOUNT_HEALTH{'/mnt/stale'};
$slog = PVE::NasMount::reconcile();
is(scalar(@$slog), 0, 'stale reconcile: healthy mount is left alone');

# recovery failure is recorded with backoff and retried later
$MOUNT_HEALTH{'/mnt/stale'} = 0;
$MOUNT_FAIL = { '/mnt/stale' => 'mount: Connection timed out' };
$slog = PVE::NasMount::reconcile();
is(scalar(@$slog), 1, 'stale failure: logged');
like(
    $slog->[0],
    qr{^stale: mount /mnt/stale failed .*attempt 1, next retry in 30s},
    'stale failure: backoff recorded',
);
$slog = PVE::NasMount::reconcile();
is(scalar(@$slog), 0, 'stale failure: respects backoff');
$MOUNT_FAIL = undef;
delete $MOUNT_HEALTH{'/mnt/stale'};
$PVE::Tools::FILES{$STATE} = JSON->new->encode(
    { stale => { attempts => 1, next => 0, last_error => 'x' } },
);
$slog = PVE::NasMount::reconcile();
is(scalar(@$slog), 1, 'stale failure: normal retry runs after backoff');
like($slog->[0], qr{^stale: mounted /mnt/stale}, 'stale failure: mounted on next pass');
eval { PVE::NasMount::unmount_mount('stale') };
eval { PVE::NasMount::delete_mount('stale') };
%MOUNT_HEALTH = ();


# ===========================================================================
# M6: share a managed mount with a QEMU VM via Virtiofs
# ===========================================================================

my %QEMU_CONF;
my %QEMU_RUNNING;
my %DIR_CFG = (ids => {});
sub json_clone {
    my ($v) = @_;
    return JSON->new->decode(JSON->new->encode($v));
}
{
    no warnings 'redefine';
    *PVE::NasMount::QEMU::qemu_load_config = sub {
        my ($vmid) = @_;
        die "Configuration file does not exist\n" if !$QEMU_CONF{$vmid};
        my $c = json_clone($QEMU_CONF{$vmid});
        $c->{pending} ||= {};
        return $c;
    };
    *PVE::NasMount::QEMU::qemu_write_config = sub {
        my ($vmid, $conf) = @_;
        $QEMU_CONF{$vmid} = json_clone($conf);
        return 1;
    };
    *PVE::NasMount::QEMU::qemu_running = sub {
        my ($vmid) = @_;
        return $QEMU_RUNNING{$vmid} ? 1 : 0;
    };
    *PVE::NasMount::QEMU::qemu_lock = sub {
        my ($vmid, $code) = @_;
        return $code->();
    };
    *PVE::NasMount::QEMU::dir_load_config = sub {
        return json_clone(\%DIR_CFG);
    };
    *PVE::NasMount::QEMU::dir_write_config = sub {
        my ($cfg) = @_;
        $DIR_CFG{ids} = json_clone($cfg->{ids});
        return 1;
    };
    *PVE::NasMount::QEMU::dir_lock = sub {
        my ($code) = @_;
        return $code->();
    };
    *PVE::NasMount::QEMU::dir_validate = sub {
        my ($mid, $entry) = @_;
        die "invalid mapping id\n" if $mid !~ /^[a-z][a-z0-9_-]+$/;
        return { description => $entry->{description}, map => [ @{ $entry->{map} } ] };
    };
    *PVE::NasMount::QEMU::max_virtiofs = sub { return 10 };
    *PVE::NasMount::QEMU::current_nodename = sub { return 'pve' };
}

$QEMU_CONF{900} = { ostype => 'l26', memory => 2048 };
$QEMU_CONF{901} = { ostype => 'l26', memory => 2048 };
$QEMU_RUNNING{901} = 1;

PVE::NasMount::update_mount('qnas', {
    type => 'nfs', server => '10.10.10.8', export => '/q', target => '/mnt/qnas',
});
PVE::NasMount::update_mount('qnas-b', {
    type => 'nfs', server => '10.10.10.8', export => '/q2', target => '/mnt/qnas-b',
});

my $qr = PVE::NasMount::QEMU::add_virtiofs(900, { id => 'qnas' });
is($qr->{virtiofs}, 'virtiofs0', 'qemu: first virtiofs device is virtiofs0');
is($qr->{dirid}, 'nas-qnas', 'qemu: mapping id is nas-<mount id>');
is($qr->{target}, '/mnt/qnas', 'qemu: mapping points to the mount directory');
is($qr->{restart_required}, 0, 'qemu: stopped VM needs no restart');
is($QEMU_CONF{900}{virtiofs0}, 'dirid=nas-qnas', 'qemu: VM config virtiofs0 written');
ok(exists $DIR_CFG{ids}{'nas-qnas'}, 'qemu: directory mapping created');
is($DIR_CFG{ids}{'nas-qnas'}{map}[0], 'node=pve,path=/mnt/qnas', 'qemu: mapping path for current node');
is($DIR_CFG{ids}{'nas-qnas'}{description}, 'pve-nas-mount: qnas', 'qemu: mapping description marks plugin ownership');
like($qr->{guest_hint}, qr/mount -t virtiofs nas-qnas/, 'qemu: guest mount hint returned');

$qr = PVE::NasMount::QEMU::add_virtiofs(900, { id => 'qnas' });
is($qr->{already}, 1, 'qemu: adding the same mount again is idempotent');
is($qr->{virtiofs}, 'virtiofs0', 'qemu: same mount keeps its device');
ok(!exists $QEMU_CONF{900}{virtiofs1}, 'qemu: no duplicate device created');

$qr = PVE::NasMount::QEMU::add_virtiofs(900, { id => 'qnas-b', cache => 'always', direct_io => 1 });
is($qr->{virtiofs}, 'virtiofs1', 'qemu: second mount gets virtiofs1');
is($QEMU_CONF{900}{virtiofs1}, 'dirid=nas-qnas-b,cache=always,direct-io=1', 'qemu: cache and direct-io options written');
ok(exists $DIR_CFG{ids}{'nas-qnas-b'}, 'qemu: second mapping created');

$qr = PVE::NasMount::QEMU::add_virtiofs(901, { id => 'qnas' });
is($qr->{virtiofs}, 'virtiofs0', 'qemu: running VM gets next free device');
is($qr->{pending}, 1, 'qemu: running VM receives pending change');
is($qr->{restart_required}, 1, 'qemu: running VM must restart');
is($QEMU_CONF{901}{pending}{virtiofs0}, 'dirid=nas-qnas', 'qemu: pending virtiofs written for running VM');
ok(!exists $QEMU_CONF{901}{virtiofs0}, 'qemu: active config untouched while VM runs');
is($QEMU_CONF{901}{ostype}, 'l26', 'qemu: other VM config values untouched');

$qr = PVE::NasMount::QEMU::add_virtiofs(901, { id => 'qnas' });
is($qr->{already}, 1, 'qemu: pending device recognised as already shared');
is($qr->{restart_required}, 1, 'qemu: pending device still reports restart');

# retargeting the mount moves the directory mapping (device entry stays)
PVE::NasMount::update_mount('qnas-b', { target => '/mnt/qnas-b2' });
$qr = PVE::NasMount::QEMU::add_virtiofs(900, { id => 'qnas-b' });
is($qr->{already}, 1, 'qemu: retarget keeps existing virtiofs device');
is($DIR_CFG{ids}{'nas-qnas-b'}{map}[0], 'node=pve,path=/mnt/qnas-b2', 'qemu: mapping path follows mount target');

# mapping entries for other cluster nodes are preserved
$DIR_CFG{ids}{'nas-qnas'}{map} = ['node=other,path=/x', 'node=pve,path=/mnt/old'];
PVE::NasMount::QEMU::add_virtiofs(900, { id => 'qnas' });
is_deeply(
    $DIR_CFG{ids}{'nas-qnas'}{map},
    ['node=other,path=/x', 'node=pve,path=/mnt/qnas'],
    'qemu: other node mappings kept, current node updated',
);

# foreign mapping with the same id is never overwritten
$DIR_CFG{ids}{'nas-qnas-b'} = { description => 'manual mapping', map => ['node=pve,path=/mnt/qnas-b2'] };
ok(!eval { PVE::NasMount::QEMU::add_virtiofs(900, { id => 'qnas-b' }); },
    'qemu: foreign directory mapping is not overwritten');
like($@, qr/不是本插件创建/, 'qemu: conflict error names the foreign mapping');
is($DIR_CFG{ids}{'nas-qnas-b'}{description}, 'manual mapping', 'qemu: foreign mapping untouched');

# validation
ok(!eval { PVE::NasMount::QEMU::add_virtiofs(900, { id => 'nosuch' }); }, 'qemu: unknown mount rejected');
like($@, qr/不存在/, 'qemu: unknown mount error');
PVE::NasMount::update_mount('qoff', {
    type => 'nfs', server => '10.10.10.8', export => '/off', target => '/mnt/qoff', enabled => 0,
});
ok(!eval { PVE::NasMount::QEMU::add_virtiofs(900, { id => 'qoff' }); }, 'qemu: unmounted mount rejected');
like($@, qr/未挂载/, 'qemu: unmounted error explains what to do');
ok(!eval { PVE::NasMount::QEMU::add_virtiofs(900, { id => 'qnas', cache => 'bogus' }); },
    'qemu: invalid cache mode rejected');
ok(!eval { PVE::NasMount::QEMU::add_virtiofs(50, { id => 'qnas' }); }, 'qemu: invalid vmid rejected');
ok(!eval { PVE::NasMount::QEMU::add_virtiofs(999, { id => 'qnas' }); }, 'qemu: unknown VM rejected');
{
    no warnings 'redefine';
    *PVE::NasMount::QEMU::max_virtiofs = sub { return 2 };
}
# all two slots are occupied (virtiofs0 and virtiofs1) -> next new mount must fail
$QEMU_CONF{902} = { ostype => 'l26', memory => 1024, virtiofs0 => 'dirid=other0', virtiofs1 => 'dirid=other1' };
ok(!eval { PVE::NasMount::QEMU::add_virtiofs(902, { id => 'qnas' }); }, 'qemu: virtiofs device limit enforced');
like($@, qr/上限/, 'qemu: limit error mentions the limit');
{
    no warnings 'redefine';
    *PVE::NasMount::QEMU::max_virtiofs = sub { return 10 };
}


done_testing();
