package PVE::NasMount::PVEStorage;

# PVE::NasMount::PVEStorage - register managed NFS/SMB mounts as PVE storage
#
# A managed mount can optionally be exposed as a PVE "dir" storage in
# /etc/pve/storage.cfg, so VMs/CTs/backups can use it directly from the PVE
# GUI (Datacenter -> Storage).  PVE::Storage is only loaded lazily so the
# offline unit tests can replace the helpers below.
#
# This file is part of pve-nas-mount, licensed under AGPL-3.0-or-later.

use strict;
use warnings;
use utf8;

my $DEFAULT_CONTENT = 'backup,iso,vztmpl,import';
my @CONTENT_TYPES = qw(backup iso vztmpl images rootdir snippets import);
my $STORAGE_ID_RE = qr/^[a-z][a-z0-9_.-]{0,48}[a-z0-9]$/;

sub default_content { return $DEFAULT_CONTENT; }
sub content_types   { return @CONTENT_TYPES; }

# ---------------------------------------------------------------------------
# validation helpers
# ---------------------------------------------------------------------------

sub check_storage_id {
    my ($sid) = @_;

    die "PVE 存储 ID 不能为空\n" if !defined($sid) || !length($sid);
    $sid = "$sid";
    die
        "PVE 存储 ID '$sid' 不合法：需以小写字母开头、以字母或数字结尾，只能包含小写字母、数字、'-'、'_'、'.'（2-50 个字符）\n"
        if $sid !~ $STORAGE_ID_RE;
    return $sid;
}

sub check_content {
    my ($content) = @_;

    my %allowed = map { $_ => 1 } @CONTENT_TYPES;
    my (@out, %seen);
    for my $c (split(/,/, defined($content) ? lc($content) : '')) {
        $c =~ s/^\s+|\s+$//g;
        next if !length($c);
        die "不支持的存储内容类型 '$c'（可选: @CONTENT_TYPES）\n" if !$allowed{$c};
        push @out, $c if !$seen{$c}++;
    }
    @out = split(/,/, $DEFAULT_CONTENT) if !@out;
    return join(',', @out);
}

sub storage_id_for {
    my ($id, $def) = @_;

    my $sid =
        (defined($def->{storage_id}) && length($def->{storage_id})) ? $def->{storage_id} : $id;
    return check_storage_id($sid);
}

# optional storage directory (default: empty = follow the mount target).
# PVE dir storage may use a subdirectory below the mount point (for example
# /mnt/nas/pve for backups); it must stay below the managed mount target.
sub check_storage_path {
    my ($path, $target) = @_;

    $path //= '';
    $path =~ s/^\s+|\s+$//g;
    return '' if !length($path);

    die "存储目录不能包含换行符或 NUL\n" if $path =~ /[\r\n\0]/;
    die "存储目录必须是绝对路径: '$path'\n" if $path !~ m{^/};
    die "存储目录包含非法字符: '$path'\n" if $path !~ m{^/[A-Za-z0-9._/-]+$};
    die "存储目录不能包含 '..': '$path'\n" if $path =~ m{(^|/)\.\.(/|$)};

    $path =~ s{/+}{/}g;
    $path =~ s{/$}{} if length($path) > 1;
    die "存储目录不能是根目录 '/'\n" if $path eq '/';

    if (defined($target) && length($target)) {
        die "存储目录 '$path' 必须位于挂载目录 '$target' 内（或留空跟随挂载目录）\n"
            if $path ne $target && index($path, "$target/") != 0;
        return '' if $path eq $target;
    }
    return $path;
}

# ---------------------------------------------------------------------------
# PVE::Storage bindings (overridden in the offline unit tests)
# ---------------------------------------------------------------------------

sub storage_load {
    require PVE::Storage;
    return PVE::Storage::config();
}

sub storage_write {
    my ($cfg) = @_;
    require PVE::Storage;
    PVE::Storage::write_config($cfg);
}

sub storage_lock {
    my ($code) = @_;
    require PVE::Storage;
    PVE::Storage::lock_storage_config($code, "无法修改 PVE 存储配置");
}

sub storage_validate {
    my ($sid, $scfg) = @_;
    require PVE::Storage::Plugin;
    my $plugin = PVE::Storage::Plugin->lookup('dir');
    my $opts = $plugin->check_config($sid, $scfg, 1, 0);
    return $opts;
}

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

sub content_list {
    my ($content) = @_;
    return sort keys %$content if ref($content) eq 'HASH';
    return sort grep { length } split(/,/, ($content // ''));
}

sub truthy_bool {
    my ($v) = @_;
    return 0 if !defined($v);
    return 1 if $v eq '1' || $v eq 'yes' || $v eq 'true' || $v eq 'on';
    return 0;
}

sub norm_is_mountpoint {
    my ($v) = @_;
    return '' if !defined $v;
    $v = "$v";
    return '' if !length($v);
    return '1' if $v eq '1' || lc($v) eq 'yes' || lc($v) eq 'true' || lc($v) eq 'on';
    return '0' if $v eq '0' || lc($v) eq 'no' || lc($v) eq 'false' || lc($v) eq 'off';
    return $v;
}

sub desired_scfg {
    my ($def) = @_;

    my $target = $def->{target};
    my $spath =
        (defined($def->{storage_path}) && length($def->{storage_path}))
        ? $def->{storage_path}
        : $target;
    # PVE's dir plugin accepts a path in is_mountpoint: a boolean 1 checks the
    # storage path itself, while a path string checks that mount point.  When
    # the storage lives in a subdirectory below the mount target, gate it on
    # the mount target so it still goes offline when the NAS is not mounted.
    my $is_mp = ($spath eq $target) ? 1 : $target;
    return {
        type               => 'dir',
        path               => $spath,
        content            => check_content($def->{storage_content} // $DEFAULT_CONTENT),
        shared             => $def->{storage_shared} ? 1 : 0,
        'is_mountpoint'    => $is_mp,
        'create-base-path' => 1,
        'create-subdirs'   => 1,
    };
}

sub same_scfg {
    my ($have, $want) = @_;

    return 0 if ($have->{type} // '') ne ($want->{type} // '');
    return 0 if ($have->{path} // '') ne ($want->{path} // '');
    return 0
        if (join(',', content_list($have->{content})) ne join(',', content_list($want->{content})));
    return 0 if (($have->{shared} ? 1 : 0) != ($want->{shared} ? 1 : 0));
    return 0
        if norm_is_mountpoint($have->{is_mountpoint}) ne norm_is_mountpoint($want->{is_mountpoint});
    return 1;
}

# ---------------------------------------------------------------------------
# operations
# ---------------------------------------------------------------------------

sub upsert_storage {
    my ($sid, $def, $old_target) = @_;

    $sid = check_storage_id($sid);
    my $want = desired_scfg($def);
    my $result = { created => 0, updated => 0, unchanged => 0 };

    storage_lock(
        sub {
            my $cfg = storage_load();
            my $existing = $cfg->{ids}{$sid};

            if ($existing) {
                if (($existing->{type} // '') ne 'dir') {
                    my $t = $existing->{type} // '?';
                    die "PVE 存储 '$sid' 已存在且类型为 '$t'，请换一个存储 ID 或先删除该存储\n";
                }
                my $ep = $existing->{path} // '';
                if ($ep ne $want->{path} && (!defined($old_target) || $ep ne $old_target)) {
                    die "PVE 存储 '$sid' 已存在且指向目录 '$ep'，与 '$want->{path}' 冲突；请换一个存储 ID\n";
                }
            }

            my $opts = eval { storage_validate($sid, $want) };
            if ($@) {
                my $e = $@;
                $e =~ s/\s+$//;
                die "注册 PVE 存储 '$sid' 失败: $e\n";
            }

            if ($existing && same_scfg($existing, $opts)) {
                $result->{unchanged} = 1;
                return;
            }

            $cfg->{ids}{$sid} = $opts;
            storage_write($cfg);
            $result->{ $existing ? 'updated' : 'created' } = 1;
        },
    );

    return $result;
}

sub remove_storage {
    my ($sid, $expected_path) = @_;

    my $result = { removed => 0, skipped => 0 };
    return $result if !defined($sid) || !length($sid);

    storage_lock(
        sub {
            my $cfg = storage_load();
            my $existing = $cfg->{ids}{$sid};
            return if !$existing;

            my $type = $existing->{type} // '';
            my $path = $existing->{path} // '';
            # never delete a storage that was not created for this mount
            if ($type ne 'dir' || (defined($expected_path) && $path ne $expected_path)) {
                $result->{skipped} = 1;
                return;
            }
            delete $cfg->{ids}{$sid};
            storage_write($cfg);
            $result->{removed} = 1;
        },
    );

    return $result;
}

# synchronise the PVE storage entry with a mount definition change
# ($old_def / $new_def may be undef when creating / deleting)
sub sync {
    my ($old_def, $new_def, $mount_id) = @_;

    my $old_on = ($old_def && $old_def->{pve_storage}) ? 1 : 0;
    my $new_on = ($new_def && $new_def->{pve_storage}) ? 1 : 0;
    my $old_sid = $old_on ? storage_id_for($mount_id, $old_def) : undef;
    my $new_sid = $new_on ? storage_id_for($mount_id, $new_def) : undef;

    my $old_path = $old_on ? desired_scfg($old_def)->{path} : undef;
    my $res = {};
    if ($new_on) {
        my $expect_old = ($old_on && $old_sid eq $new_sid) ? $old_path : undef;
        my $r = upsert_storage($new_sid, $new_def, $expect_old);
        $res->{storage} = $new_sid;
        $res->{created} = 1 if $r->{created};
        $res->{updated} = 1 if $r->{updated};
    }
    if ($old_on && (!$new_on || $old_sid ne $new_sid)) {
        my $r = remove_storage($old_sid, $old_path);
        $res->{removed} = $old_sid if $r->{removed};
        $res->{warning} = "PVE 存储 '$old_sid' 已被手动修改，未自动删除" if $r->{skipped};
    }
    return $res;
}

1;
