package PVE::NasMount::LXC;

# PVE::NasMount::LXC - bind mount management for LXC containers
#
# Adds/removes mpN entries (host path binds) of containers through
# PVE::LXC::Config, and keeps a systemd drop-in for each container so that
# containers which bind a managed NAS mount are started after that mount.
#
# This file is part of pve-nas-mount, licensed under AGPL-3.0-or-later.

use strict;
use warnings;
use utf8;

use File::Basename qw(dirname);
use File::Path qw(make_path);

use PVE::Tools;
use PVE::LXC::Config;

use PVE::NasMount;

my $DROPIN_TEMPLATE = '/etc/systemd/system/pve-container@%d.service.d/nas-mounts.conf';
my $MAX_MP = 255;

my $CONTAINER_PATH_RE = qr{^/[A-Za-z0-9._/@-]+$};

# ---------------------------------------------------------------------------
# helpers (overridable from tests)
# ---------------------------------------------------------------------------

sub source_exists {
    my ($path) = @_;
    return -d $path;
}

sub remove_file {
    my ($file) = @_;
    return unlink $file;
}

# ---------------------------------------------------------------------------
# validation
# ---------------------------------------------------------------------------

sub check_vmid {
    my ($vmid) = @_;

    die "无效的容器 ID '$vmid'\n"
        if !defined($vmid) || $vmid !~ /^\d+$/ || $vmid < 100 || $vmid > 999999999;
    return int($vmid);
}

sub check_source {
    my ($source) = @_;

    die "源路径不能为空\n" if !defined($source) || !length($source);
    die "源路径必须是绝对路径: '$source'\n" if $source !~ m{^/};
    die "源路径包含非法字符: '$source'\n" if $source !~ $CONTAINER_PATH_RE;
    die "源路径不能包含 '..': '$source'\n" if $source =~ m{(^|/)\.\.(/|$)};

    $source =~ s{/+}{/}g;
    $source =~ s{/$}{} if length($source) > 1;
    die "源路径不能是根目录 '/'\n" if $source eq '/';
    return $source;
}

sub check_target {
    my ($target) = @_;

    die "容器内路径不能为空\n" if !defined($target) || !length($target);
    die "容器内路径必须是绝对路径: '$target'\n" if $target !~ m{^/};
    die "容器内路径包含非法字符: '$target'\n" if $target !~ $CONTAINER_PATH_RE;
    die "容器内路径不能包含 '..': '$target'\n" if $target =~ m{(^|/)\.\.(/|$)};

    $target =~ s{/+}{/}g;
    $target =~ s{/$}{} if length($target) > 1;
    die "容器内路径不能是根目录 '/'\n" if $target eq '/';
    return $target;
}

sub check_mp {
    my ($mp) = @_;

    die "无效的挂载点编号 '$mp'（格式为 mp0 .. mp$MAX_MP）\n"
        if !defined($mp) || $mp !~ /^mp(\d+)$/ || $1 > $MAX_MP;
    return $mp;
}

# ---------------------------------------------------------------------------
# mount point string <-> hash
# ---------------------------------------------------------------------------

# "local-lvm:vm-106-disk-1,mp=/data,size=8G" or "/mnt/nas,mp=/mnt/nas"
sub parse_mp_value {
    my ($value) = @_;

    my %res;
    for my $part (split(/,/, $value // '')) {
        $part =~ s/^\s+|\s+$//g;
        next if !length($part);
        if ($part =~ /^([a-z_]+)=(.+)$/) {
            my ($k, $v) = ($1, $2);
            next if $k eq 'volume';    # legacy alias for the file
            $res{$k} = $v;
        } else {
            $res{file} = $part;
        }
    }

    my $file = $res{file} // '';
    if ($file =~ m{^/dev/}) {
        $res{type} = 'device';
    } elsif ($file =~ m{^/}) {
        $res{type} = 'bind';
    } else {
        $res{type} = 'volume';
    }
    $res{file} = $file;
    return \%res;
}

my @MP_OPT_ORDER = qw(mp size ro backup quota acl mountoptions keepattrs idmap replicate);

sub print_mp_value {
    my ($info) = @_;

    my @parts = ($info->{file});
    for my $k (@MP_OPT_ORDER) {
        next if !defined($info->{$k}) || $info->{$k} eq '';
        push @parts, "$k=$info->{$k}";
    }
    return join(',', @parts);
}

# ---------------------------------------------------------------------------
# container state
# ---------------------------------------------------------------------------

sub container_status {
    my ($vmid) = @_;

    my ($rc, $out) = PVE::NasMount::run_cmd(10, 'pct', 'status', $vmid);
    return 'unknown' if $rc != 0;
    return $1 if $out =~ /status:\s*(\S+)/;
    return 'unknown';
}

sub load_container_config {
    my ($vmid) = @_;

    my $conf = eval { PVE::LXC::Config->load_config($vmid) };
    if ($@ || ref($conf) ne 'HASH') {
        my $e = $@ || "unknown error\n";
        $e =~ s/\s+$//;
        die "读取容器 $vmid 配置失败: $e\n";
    }
    return $conf;
}

# find the managed mount (longest matching target) a host path belongs to
sub find_managed_for_source {
    my ($cfg, $source) = @_;

    return undef if !defined($source) || !length($source);
    my $best;
    for my $id (keys %{ $cfg->{mounts} // {} }) {
        my $target = $cfg->{mounts}{$id}{target};
        next if !defined($target) || !length($target);
        next if $source ne $target && index($source, "$target/") != 0;
        $best = $id if !defined($best) || length($target) > length($cfg->{mounts}{$best}{target});
    }
    return $best;
}

# ---------------------------------------------------------------------------
# systemd drop-in: start container after its NAS mount is available
# ---------------------------------------------------------------------------

sub dropin_file {
    my ($vmid) = @_;
    return sprintf($DROPIN_TEMPLATE, $vmid);
}

sub update_container_dependencies {
    my ($vmid) = @_;

    my $conf = eval { PVE::LXC::Config->load_config($vmid) };
    return 0 if !$conf || ref($conf) ne 'HASH';

    my $cfg = PVE::NasMount::load_config();

    my (@paths, %seen);
    for my $key (sort keys %$conf) {
        next if $key !~ /^mp\d+$/;
        my $info = parse_mp_value($conf->{$key});
        next if ($info->{type} // '') ne 'bind';
        next if !defined(find_managed_for_source($cfg, $info->{file}));
        push @paths, $info->{file} if !$seen{ $info->{file} }++;
    }

    my $file = dropin_file($vmid);

    if (!@paths) {
        my $old = eval { PVE::Tools::file_get_contents($file) };
        return 0 if !defined($old);
        remove_file($file);
        rmdir(dirname($file));
        PVE::NasMount::run_cmd(15, 'systemctl', 'daemon-reload');
        return 1;
    }

    my $content = "[Unit]\nRequiresMountsFor=" . join(' ', sort @paths) . "\n";
    my $old = eval { PVE::Tools::file_get_contents($file) };
    return 0 if defined($old) && $old eq $content;

    make_path(dirname($file));
    PVE::Tools::file_set_contents($file, $content, 0644);
    PVE::NasMount::run_cmd(15, 'systemctl', 'daemon-reload');
    return 1;
}

sub update_all_dependencies {
    my $files = PVE::NasMount::lxc_config_files();
    my $changed = 0;
    for my $entry (@$files) {
        $changed += update_container_dependencies($entry->[0]);
    }
    return $changed;
}

# ---------------------------------------------------------------------------
# list / add / update / remove
# ---------------------------------------------------------------------------

sub list_mountpoints {
    my ($vmid) = @_;

    check_vmid($vmid);

    my $conf = load_container_config($vmid);
    my $cfg = PVE::NasMount::load_config();
    my $mounted = PVE::NasMount::mounted_targets();
    my $status = container_status($vmid);

    my @res;
    for my $key (sort keys %$conf) {
        next if $key !~ /^(mp\d+)$/;
        my $mp = $1;
        my $info = parse_mp_value($conf->{$key});

        my %item = (
            vmid    => int($vmid),
            key     => $key,
            mp      => $mp,
            type    => $info->{type},
            source  => $info->{file},
            raw     => $conf->{$key},
            status  => $status,
            ro      => $info->{ro} ? 1 : 0,
            managed => 0,
        );
        $item{target} = $info->{mp} if defined $info->{mp};
        $item{backup} = $info->{backup} ? 1 : 0 if defined $info->{backup};

        if ($info->{type} eq 'bind') {
            my $id = find_managed_for_source($cfg, $info->{file});
            if (defined($id)) {
                $item{managed} = 1;
                $item{managed_id} = $id;
            }
            $item{source_mounted} = exists($mounted->{ $info->{file} }) ? 1 : 0;
        }

        push @res, \%item;
    }

    return { vmid => int($vmid), status => $status, mountpoints => \@res };
}

# create or replace a bind mount point (mpN) of a container
# params: mp (optional, auto when omitted), id (managed mount), source, target, ro, backup
sub set_mountpoint {
    my ($vmid, $params) = @_;

    check_vmid($vmid);
    $params //= {};

    my $cfg = PVE::NasMount::load_config();
    my $conf = load_container_config($vmid);

    my ($source, $managed_id);
    if (defined($params->{id}) && length($params->{id})) {
        my $def = $cfg->{mounts}{ $params->{id} }
            or die "插件中没有名为 '$params->{id}' 的挂载点\n";
        $managed_id = $params->{id};
        $source = $def->{target};
    }
    $source = $params->{source} if defined($params->{source}) && length($params->{source});
    die "必须指定源路径（source）或插件挂载点（id）\n" if !defined($source) || !length($source);
    $source = check_source($source);

    my @warnings;

    my $mounted = PVE::NasMount::mounted_targets();
    if (!exists $mounted->{$source}) {
        if (defined $managed_id) {
            push @warnings, "挂载点 '$managed_id' 当前未挂载，容器启动前请先挂载它";
        } else {
            push @warnings, "源路径 $source 当前不是挂载点，容器内将绑定一个普通目录";
        }
    }
    if (!source_exists($source)) {
        die "源路径 $source 在主机上不存在，请先创建或检查路径\n";
    }

    my $target = $params->{target};
    $target = $source if !defined($target) || !length($target);
    $target = check_target($target);

    # pick or validate the mount point number
    my $mp = $params->{mp};
    if (defined($mp) && length($mp)) {
        $mp = check_mp($mp);
    } else {
        # refuse to add the same source twice
        for my $key (sort keys %$conf) {
            next if $key !~ /^mp\d+$/;
            my $info = parse_mp_value($conf->{$key});
            next if ($info->{type} // '') ne 'bind';
            if ($info->{file} eq $source && ($info->{mp} // '') eq $target) {
                die "源路径 $source 已经以 $key 挂载到容器 $vmid:$target，如需修改请编辑 $key\n";
            }
        }
        my %used = map { $_ => 1 } grep { /^mp\d+$/ } keys %$conf;
        for my $i (0 .. $MAX_MP) {
            if (!$used{"mp$i"}) {
                $mp = "mp$i";
                last;
            }
        }
        die "容器 $vmid 的挂载点数量已达上限（" . ($MAX_MP + 1) . " 个）\n" if !defined $mp;
    }

    my $info = { file => $source, mp => $target };
    $info->{ro} = 1 if $params->{ro};
    $info->{backup} = $params->{backup} ? 1 : 0 if defined $params->{backup};

    my $existed = exists($conf->{$mp}) ? 1 : 0;
    $conf->{$mp} = print_mp_value($info);
    PVE::LXC::Config->write_config($vmid, $conf);

    my $dropin_changed = update_container_dependencies($vmid);
    my $status = container_status($vmid);

    my %res = (
        vmid             => int($vmid),
        mp               => $mp,
        key              => $mp,
        source           => $source,
        target           => $target,
        ro               => $params->{ro} ? 1 : 0,
        created          => $existed ? 0 : 1,
        replaced         => $existed ? 1 : 0,
        status           => $status,
        restart_required => ($status eq 'running') ? 1 : 0,
        dropin_changed   => $dropin_changed ? 1 : 0,
    );
    $res{managed_id} = $managed_id if defined $managed_id;
    $res{warning} = join('；', @warnings) if @warnings;

    return \%res;
}

sub delete_mountpoint {
    my ($vmid, $mp) = @_;

    check_vmid($vmid);
    $mp = check_mp($mp);

    my $conf = load_container_config($vmid);
    die "容器 $vmid 没有挂载点 $mp\n" if !exists($conf->{$mp});

    my $info = parse_mp_value($conf->{$mp});
    delete $conf->{$mp};
    PVE::LXC::Config->write_config($vmid, $conf);

    my $dropin_changed = update_container_dependencies($vmid);
    my $status = container_status($vmid);

    return {
        vmid             => int($vmid),
        mp               => $mp,
        source           => $info->{file},
        deleted          => 1,
        status           => $status,
        restart_required => ($status eq 'running') ? 1 : 0,
        dropin_changed   => $dropin_changed ? 1 : 0,
    };
}

1;

__END__

=encoding utf-8

=head1 NAME

PVE::NasMount::LXC - container bind mount point management

=head1 DESCRIPTION

Manages C<mpN> entries of LXC containers that bind a host directory
(typically a NAS mount managed by this plugin), and maintains a systemd
drop-in C<pve-container@E<lt>vmidE<gt>.service.d/nas-mounts.conf> with
C<RequiresMountsFor=> so the container starts after its network mounts.

=cut
