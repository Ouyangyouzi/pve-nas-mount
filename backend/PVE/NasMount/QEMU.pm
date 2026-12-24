package PVE::NasMount::QEMU;

# PVE::NasMount::QEMU - expose managed NFS/SMB mounts to QEMU VMs via Virtiofs
#
# A managed mount directory is shared with a VM as a Virtiofs device:
#   1. a PVE directory mapping (<id> -> path on this node) is created in
#      /etc/pve/mapping/directory.cfg
#   2. virtiofsN: dirid=<mapping>[,cache=...,direct-io=1] is added to the
#      VM config (written to "pending" if the VM is currently running)
#
# This file is part of pve-nas-mount, licensed under AGPL-3.0-or-later.

use strict;
use warnings;
use utf8;

use PVE::NasMount;

my $MAPPING_PREFIX = 'nas-';
my $MAPPING_DESC   = 'pve-nas-mount: ';
my @CACHE_MODES    = qw(auto always metadata never);

# ---------------------------------------------------------------------------
# overridable helpers (replaced by in-memory fakes in the offline tests)
# ---------------------------------------------------------------------------

sub current_nodename { require PVE::INotify; return PVE::INotify::nodename(); }

sub max_virtiofs {
    require PVE::QemuServer::Virtiofs;
    return PVE::QemuServer::Virtiofs::max_virtiofs();
}

sub qemu_load_config {
    my ($vmid) = @_;
    require PVE::QemuConfig;
    return PVE::QemuConfig->load_config($vmid);
}

sub qemu_write_config {
    my ($vmid, $conf) = @_;
    require PVE::QemuConfig;
    PVE::QemuConfig->write_config($vmid, $conf);
}

sub qemu_running {
    my ($vmid) = @_;
    require PVE::QemuServer::Helpers;
    return PVE::QemuServer::Helpers::vm_running_locally($vmid) ? 1 : 0;
}

sub qemu_lock {
    my ($vmid, $code) = @_;
    require PVE::QemuConfig;
    require PVE::Tools;
    my $lock = PVE::QemuConfig->config_file_lock($vmid);
    my $res;
    PVE::Tools::lock_file($lock, 10, sub { $res = $code->(); });
    die $@ if $@;
    return $res;
}

sub dir_load_config {
    require PVE::Mapping::Dir;
    return PVE::Mapping::Dir::config();
}

sub dir_write_config {
    my ($cfg) = @_;
    require PVE::Mapping::Dir;
    PVE::Mapping::Dir::write_dir_config($cfg);
}

sub dir_lock {
    my ($code) = @_;
    require PVE::Mapping::Dir;
    PVE::Mapping::Dir::lock_dir_config($code, "无法修改 PVE 目录映射配置");
}

sub dir_validate {
    my ($mid, $entry) = @_;
    require PVE::Mapping::Dir;
    my $plugin = PVE::Mapping::Dir->lookup('dir');
    my $opts = $plugin->check_config($mid, $entry, 1, 1);
    PVE::Mapping::Dir::assert_valid_map_list($opts->{map});
    return $opts;
}

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

sub check_vmid {
    my ($vmid) = @_;

    die "无效的虚拟机 ID '$vmid'\n"
        if !defined($vmid) || $vmid !~ /^\d+$/ || $vmid < 100 || $vmid > 999999999;
    return int($vmid);
}

sub mapping_id_for {
    my ($mount_id) = @_;

    die "挂载点 ID 不能为空\n" if !defined($mount_id) || !length($mount_id);
    my $mid = $MAPPING_PREFIX . $mount_id;
    die "无法从挂载点 ID '$mount_id' 生成目录映射 ID\n"
        if $mid !~ /^[a-z][a-z0-9_-]+$/;
    return $mid;
}

sub parse_map_entry {
    my ($s) = @_;

    my %h;
    for my $p (split(/,/, $s // '')) {
        my ($k, $v) = split(/=/, $p, 2);
        $h{$k} = $v if defined($k) && defined($v);
    }
    return \%h;
}

sub parse_virtiofs_value {
    my ($val) = @_;

    my %h;
    for my $p (split(/,/, $val // '')) {
        next if !length($p);
        my ($k, $v) = split(/=/, $p, 2);
        if (defined($v)) {
            $h{$k} = $v;
        } elsif (!exists $h{dirid}) {
            $h{dirid} = $k; # default key
        }
    }
    return \%h;
}

# create or update the directory mapping nas-<mount_id> for this node
sub ensure_mapping {
    my ($mount_id, $target, $nodename) = @_;

    my $mid = mapping_id_for($mount_id);
    dir_lock(
        sub {
            my $cfg = dir_load_config();
            $cfg->{ids} ||= {};
            my $old = $cfg->{ids}{$mid};

            if ($old && defined($old->{description}) && $old->{description} !~ /^\Q$MAPPING_DESC\E/) {
                die "目录映射 '$mid' 已存在且不是本插件创建的，请先改名或删除该映射\n";
            }

            my (@maps, $found);
            for my $m (@{ $old->{map} // [] }) {
                my $e = parse_map_entry($m);
                if (($e->{node} // '') eq $nodename) {
                    $found = 1;
                    push @maps, (($e->{path} // '') eq $target) ? $m : "node=$nodename,path=$target";
                } else {
                    push @maps, $m;
                }
            }
            push @maps, "node=$nodename,path=$target" if !$found;

            my $opts = dir_validate(
                $mid,
                { description => $MAPPING_DESC . $mount_id, map => \@maps },
            );

            my $same = 0;
            if ($old) {
                $same = 1
                    if ($old->{description} // '') eq ($opts->{description} // '')
                    && join("\n", @{ $old->{map} // [] }) eq join("\n", @{ $opts->{map} // [] });
            }
            if (!$same) {
                $cfg->{ids}{$mid} = $opts;
                dir_write_config($cfg);
            }
        },
    );
    return $mid;
}

# ---------------------------------------------------------------------------
# public API
# ---------------------------------------------------------------------------

sub add_virtiofs {
    my ($vmid, $param) = @_;

    $vmid = check_vmid($vmid);
    $param //= {};

    my $mount_id = $param->{id};
    die "缺少挂载点 ID（id）\n" if !defined($mount_id) || !length($mount_id);
    PVE::NasMount::check_id($mount_id);

    my $cfg = PVE::NasMount::load_config();
    my $def = $cfg->{mounts}{$mount_id} or die "挂载点 '$mount_id' 不存在\n";
    my $target = $def->{target};

    my $mounted = PVE::NasMount::mounted_targets();
    die "挂载点 '$mount_id' 当前未挂载（$target），请先在「NAS 挂载」里挂载它\n"
        if !$mounted->{$target};
    die "挂载点 '$mount_id' 当前挂载的来源与配置不一致，请先修正后再共享给虚拟机\n"
        if defined($mounted->{$target}{source})
        && $mounted->{$target}{source} ne PVE::NasMount::source_string($def);

    my $cache = $param->{cache} // 'auto';
    die "不支持的缓存策略 '$cache'（可选: @CACHE_MODES）\n"
        if !grep { $_ eq $cache } @CACHE_MODES;
    my $direct_io = $param->{direct_io} ? 1 : 0;

    # fail early for an unknown VM before touching mappings
    qemu_load_config($vmid);

    my $nodename = current_nodename();
    my $mid = ensure_mapping($mount_id, $target, $nodename);
    my $max = max_virtiofs();

    my $res = qemu_lock(
        $vmid,
        sub {
            my $conf = qemu_load_config($vmid);
            $conf->{pending} ||= {};

            my ($free, $existing);
            for my $i (0 .. $max - 1) {
                my $key = "virtiofs$i";
                my $cur = $conf->{$key};
                my $pnd = $conf->{pending}{$key};
                if (defined($cur)) {
                    my $p = parse_virtiofs_value($cur);
                    if (($p->{dirid} // '') eq $mid) {
                        $existing = $key;
                        last;
                    }
                    next;
                }
                if (defined($pnd)) {
                    my $p = parse_virtiofs_value($pnd);
                    if (($p->{dirid} // '') eq $mid) {
                        $existing = $key;
                        last;
                    }
                    next;
                }
                $free = $i if !defined($free);
            }

            if (defined($existing)) {
                return {
                    virtiofs         => $existing,
                    dirid            => $mid,
                    target           => $target,
                    already          => 1,
                    pending          => defined($conf->{pending}{$existing}) ? 1 : 0,
                    restart_required => defined($conf->{pending}{$existing}) ? qemu_running($vmid) : 0,
                };
            }

            die "虚拟机 $vmid 的 Virtiofs 设备数量已达上限（$max 个）\n" if !defined($free);

            my $key = "virtiofs$free";
            my $value = "dirid=$mid";
            $value .= ",cache=$cache" if $cache ne 'auto' || $direct_io;
            $value .= ",direct-io=1" if $direct_io;

            my $running = qemu_running($vmid);
            if ($running) {
                $conf->{pending}{$key} = $value;
            } else {
                $conf->{$key} = $value;
            }
            qemu_write_config($vmid, $conf);

            return {
                virtiofs         => $key,
                dirid            => $mid,
                target           => $target,
                pending          => $running ? 1 : 0,
                restart_required => $running ? 1 : 0,
            };
        },
    );

    $res->{vmid} = $vmid;
    $res->{id} = $mount_id;
    $res->{guest_hint} = "Linux 虚拟机内执行: mount -t virtiofs $mid /mnt/$mount_id";
    return $res;
}

1;
