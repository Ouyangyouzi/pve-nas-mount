package PVE::NasMount;

# PVE::NasMount - core library for the pve-nas-mount plugin
#
# Manages host-side NFS / SMB (cifs) mounts for Proxmox VE:
#   - definitions are stored in /etc/pve/priv/nas-mounts.json
#   - /etc/fstab only gets a clearly marked, plugin owned block per mount
#   - SMB credentials are rendered into /etc/nas-credentials/<id>.cred (0600)
#   - runtime retry state lives in /run/pve-nas/state.json
#
# This file is part of pve-nas-mount, licensed under AGPL-3.0-or-later.

use strict;
use warnings;
use utf8;

use File::Path qw(make_path);
use JSON ();
use POSIX qw(strftime);
use Time::HiRes ();

use PVE::Tools;
use PVE::NasMount::PVEStorage;

# ---------------------------------------------------------------------------
# constants
# ---------------------------------------------------------------------------

my $CONFIG_FILE = '/etc/pve/priv/nas-mounts.json';
my $CONFIG_DIR  = '/etc/pve/priv';
my $CRED_DIR    = '/etc/nas-credentials';
my $FSTAB       = '/etc/fstab';
my $BACKUP_DIR  = '/var/backups/pve-nas';
my $STATE_DIR   = '/run/pve-nas';
my $STATE_FILE  = '/run/pve-nas/state.json';
my $LXC_DIR     = '/etc/pve/lxc';

my $MARK_BEGIN_RE = qr/^# >>> pve-nas-plugin: (\S+) >>>\s*$/;
my $MARK_END_RE   = qr/^# <<< pve-nas-plugin\b/;

my $ID_RE        = qr/^[a-z][a-z0-9_-]{0,20}$/;
my $SERVER_RE    = qr/^[A-Za-z0-9](?:[A-Za-z0-9.-]{0,253}[A-Za-z0-9])?$/;
my $NFS_EXPORT_RE = qr/^\/[A-Za-z0-9._\/-]*$/;
my $SMB_SHARE_RE = qr/^[A-Za-z0-9\$._-]{1,80}$/;
my $TARGET_RE    = qr/^\/[A-Za-z0-9._\/-]+$/;
my $OPT_RE       = qr/^[A-Za-z0-9_.-]+(?:=[A-Za-z0-9_.:\/@+=,-]+)?$/;

my $DEFAULT_NFS_OPTIONS  = 'vers=4.2,rw,soft,timeo=15,retrans=2';
my $DEFAULT_CIFS_OPTIONS = 'vers=3.1.1,iocharset=utf8,file_mode=0777,dir_mode=0777,soft';

my @TARGET_BLACKLIST = qw(
    /etc /usr /bin /sbin /lib /lib32 /lib64 /libx32 /boot /dev /proc /sys
    /run /root /tmp /var /opt /usr/local/lib/pve-nas
);

my $MAX_RETRY_DELAY = 900;

# ---------------------------------------------------------------------------
# small helpers
# ---------------------------------------------------------------------------

sub now {
    return int(Time::HiRes::time());
}

# remove taint from data read out of the config or state file
# (pvedaemon and pveproxy run perl with -T)
sub untaint_data {
    my ($v) = @_;
    return $v if !defined($v);

    my $ref = ref($v);
    if ($ref eq 'HASH') {
        $v->{$_} = untaint_data($v->{$_}) for keys %$v;
        return $v;
    }
    if ($ref eq 'ARRAY') {
        return [ map { untaint_data($_) } @$v ];
    }
    return $v if $ref;

    my ($res) = ($v =~ /^(.*)$/s);
    return 0 + $res if $res =~ /^-?\d+$/;
    return $res;
}

# run an external command without a shell; never dies on failure
# returns ($exit_code, $stdout, $stderr); exit_code is 0 on success, 255 on error
sub run_cmd {
    my ($timeout, @cmd) = @_;

    # exec with tainted arguments dies under -T
    @cmd = map { my ($a) = (($_ // '') =~ /^(.*)$/s); $a } @cmd;

    my ($out, $err) = ('', '');
    my $ok = eval {
        PVE::Tools::run_command(
            \@cmd,
            # PVE::Tools delivers output line by line without the newline
            outfunc => sub { $out .= $_[0] . "\n" if defined($_[0]) },
            errfunc => sub { $err .= $_[0] . "\n" if defined($_[0]) },
            timeout => $timeout,
        );
        1;
    };
    $out =~ s/\s+$//;
    $err =~ s/\s+$//;
    if (!$ok) {
        my $e = $@ || "unknown error\n";
        $e =~ s/\s+$//;
        $e =~ s/^command '.*?' failed: //s;
        if (!length($err) || $e =~ m/signal|timeout|failed to execute/i) {
            $err = length($err) ? "$err\n$e" : $e;
        }
        return (255, $out, $err);
    }
    return (0, $out, $err);
}

sub unescape_mount_path {
    my ($s) = @_;
    return '' if !defined($s);
    $s =~ s/\\([0-7]{3})/chr(oct($1))/ge;
    return $s;
}

# ---------------------------------------------------------------------------
# config
# ---------------------------------------------------------------------------

sub config_file {
    return $CONFIG_FILE;
}

sub load_config {
    my $cfg = { version => 1, mounts => {} };

    my $data = eval { PVE::Tools::file_get_contents($CONFIG_FILE) };
    return $cfg if $@ || !defined($data);
    $data =~ s/^\s+|\s+$//g;
    return $cfg if !length($data);

    my $decoded = eval { JSON::decode_json($data) };
    die "无法解析配置文件 $CONFIG_FILE: $@\n" if $@;
    die "配置文件 $CONFIG_FILE 格式错误（顶层必须是对象）\n" if ref($decoded) ne 'HASH';

    $cfg = untaint_data($decoded);
    $cfg->{mounts} = {} if ref($cfg->{mounts}) ne 'HASH';
    $cfg->{version} = 1 if !defined($cfg->{version});
    return $cfg;
}

sub save_config {
    my ($cfg) = @_;

    make_path($CONFIG_DIR) if !-d $CONFIG_DIR;
    my $json = JSON->new->canonical(1)->pretty(1)->encode($cfg);
    PVE::Tools::file_set_contents($CONFIG_FILE, $json, 0600);
}

# ---------------------------------------------------------------------------
# runtime state (retry bookkeeping, pause flag)
# ---------------------------------------------------------------------------

sub load_state {
    my $state = {};

    my $data = eval { PVE::Tools::file_get_contents($STATE_FILE) };
    return $state if $@ || !defined($data) || $data !~ /\S/;

    my $decoded = eval { JSON::decode_json($data) };
    $state = untaint_data($decoded) if !$@ && ref($decoded) eq 'HASH';
    return $state;
}

sub save_state {
    my ($state) = @_;

    make_path($STATE_DIR) if !-d $STATE_DIR;
    my $json = JSON->new->canonical(1)->encode($state);
    eval { PVE::Tools::file_set_contents($STATE_FILE, $json, 0644) };
    return;
}

sub set_mount_paused {
    my ($id, $paused) = @_;

    my $state = load_state();
    my $st = $state->{$id} ||= {};
    $st->{paused} = $paused ? 1 : 0;
    save_state($state);
}

sub clear_mount_state {
    my ($id) = @_;

    my $state = load_state();
    if (exists($state->{$id})) {
        delete $state->{$id};
        save_state($state);
    }
}

# ---------------------------------------------------------------------------
# validation
# ---------------------------------------------------------------------------

sub check_id {
    my ($id) = @_;

    die "无效的挂载点 ID '$id'（只能用小写字母开头，可含字母、数字、下划线和 -，最长 21 字符）\n"
        if !defined($id) || $id !~ $ID_RE;
    return $id;
}

sub check_server {
    my ($server) = @_;

    die "无效的服务器地址 '$server'\n"
        if !defined($server) || $server !~ $SERVER_RE;
    return $server;
}

sub check_target {
    my ($target) = @_;

    die "挂载目录不能为空\n" if !defined($target) || !length($target);
    die "挂载目录必须是绝对路径: '$target'\n" if $target !~ m{^/};
    die "挂载目录包含非法字符: '$target'\n" if $target !~ $TARGET_RE;
    die "挂载目录不能包含 '..': '$target'\n" if $target =~ m{(^|/)\.\.(/|$)};

    $target =~ s{/+}{/}g;
    $target =~ s{/$}{} if length($target) > 1;

    die "挂载目录不能是根目录 '/'\n" if $target eq '/';

    for my $bad (@TARGET_BLACKLIST) {
        die "挂载目录不能位于系统目录 $bad 下: '$target'\n"
            if $target eq $bad || index($target, "$bad/") == 0;
    }
    return $target;
}

sub check_export {
    my ($export) = @_;

    die "NFS 导出路径不能为空\n" if !defined($export) || !length($export);
    die "无效的 NFS 导出路径 '$export'（必须以 / 开头，不能包含空格）\n"
        if $export !~ $NFS_EXPORT_RE;
    return $export;
}

sub check_share {
    my ($share) = @_;

    die "SMB 共享名不能为空\n" if !defined($share) || !length($share);
    die "无效的 SMB 共享名 '$share'\n" if $share !~ $SMB_SHARE_RE;
    return $share;
}

sub check_options {
    my ($options) = @_;

    $options //= '';
    $options =~ s/^\s+|\s+$//g;
    return '' if !length($options);

    my @parts;
    for my $p (split(/,/, $options)) {
        $p =~ s/^\s+|\s+$//g;
        next if !length($p);
        die "无效的挂载选项 '$p'（只允许 key 或 key=value，字符限于字母数字和 _ . - : / @ + =）\n"
            if $p !~ $OPT_RE;
        my ($k) = split(/=/, $p, 2);
        die "挂载选项 '$k' 由插件自动管理，请不要手动填写\n"
            if $k =~ m/^(?:credentials|_netdev|nofail|x-systemd\..*)$/;
        push @parts, $p;
    }
    return join(',', @parts);
}

sub check_cred_value {
    my ($name, $value) = @_;

    $value //= '';
    die "$name 不能包含换行符或 NUL\n" if $value =~ /[\r\n\0]/;
    return $value;
}

# validate + normalize a complete mount definition
# $old is the previous definition (used to keep a stored password when not changed)
sub normalize_mount {
    my ($id, $cand, $old) = @_;

    check_id($id);
    $cand //= {};
    $old //= {};

    my %n;

    my $type = $cand->{type} // $old->{type} // 'nfs';
    die "不支持的类型 '$type'（只支持 nfs 或 cifs）\n" if $type ne 'nfs' && $type ne 'cifs';
    $n{type} = $type;

    $n{server} = check_server($cand->{server} // $old->{server} // '');
    $n{target} = check_target($cand->{target} // $old->{target} // '');

    if ($type eq 'nfs') {
        $n{export} = check_export($cand->{export} // $old->{export} // '');
        my $opts = $cand->{options};
        $opts = (($old->{type} // '') eq 'nfs') ? ($old->{options} // '') : undef if !defined($opts);
        $opts = $DEFAULT_NFS_OPTIONS if !defined($opts) || !length($opts);
        $n{options} = check_options($opts);
    } else {
        $n{share} = check_share($cand->{share} // $old->{share} // '');
        my $user = $cand->{username} // $old->{username};
        $n{username} = check_cred_value('用户名', $user) if defined($user) && length($user);
        my $domain = $cand->{domain} // $old->{domain};
        $n{domain} = check_cred_value('域', $domain) if defined($domain) && length($domain);
        my $pw = $cand->{password};
        $pw = $old->{password} if !defined($pw) || !length($pw);
        $n{password} = check_cred_value('密码', $pw) if defined($pw);
        my $opts = $cand->{options};
        $opts = (($old->{type} // '') eq 'cifs') ? ($old->{options} // '') : undef if !defined($opts);
        $opts = $DEFAULT_CIFS_OPTIONS if !defined($opts) || !length($opts);
        $n{options} = check_options($opts);
    }

    for my $flag (qw(enabled netdev nofail automount)) {
        my $default = $flag eq 'automount' ? 0 : 1;
        my $v = $cand->{$flag};
        $v = $old->{$flag} if !defined($v);
        $v = $default if !defined($v);
        $n{$flag} = $v ? 1 : 0;
    }

    my $retry = $cand->{retry} // $old->{retry} // {};
    $retry = {} if ref($retry) ne 'HASH';
    my $r_enabled = $retry->{enabled};
    $r_enabled = 1 if !defined($r_enabled);
    my $r_interval = int($retry->{interval} // 30);
    my $r_max = int($retry->{max} // 0);
    $r_interval = 5 if $r_interval < 5;
    $r_interval = 3600 if $r_interval > 3600;
    $r_max = 0 if $r_max < 0;
    $r_max = 1000 if $r_max > 1000;
    $n{retry} = {
        enabled  => $r_enabled ? 1 : 0,
        interval => $r_interval,
        max      => $r_max,
    };

    if (defined(my $comment = $cand->{comment})) {
        $comment =~ s/[\r\n]+/ /g;
        $comment =~ s/^\s+|\s+$//g;
        $n{comment} = $comment if length($comment);
    }

    # optional registration as PVE "dir" storage in /etc/pve/storage.cfg
    my $ps_on = $cand->{pve_storage};
    $ps_on = $old->{pve_storage} if !defined($ps_on);
    $n{pve_storage} = $ps_on ? 1 : 0;
    if ($n{pve_storage}) {
        my $sid = defined($cand->{storage_id}) ? $cand->{storage_id} : $old->{storage_id};
        $sid = $id if !defined($sid) || !length($sid);
        $n{storage_id} = PVE::NasMount::PVEStorage::check_storage_id($sid);
        my $sc =
            defined($cand->{storage_content}) ? $cand->{storage_content} : $old->{storage_content};
        $n{storage_content} = PVE::NasMount::PVEStorage::check_content($sc);
        my $sh =
            defined($cand->{storage_shared}) ? $cand->{storage_shared} : $old->{storage_shared};
        $n{storage_shared} = $sh ? 1 : 0;
        my $sp =
            defined($cand->{storage_path}) ? $cand->{storage_path} : $old->{storage_path};
        $sp = PVE::NasMount::PVEStorage::check_storage_path($sp, $n{target});
        $n{storage_path} = $sp if length($sp);
    }

    return \%n;
}

# ---------------------------------------------------------------------------
# fstab rendering
# ---------------------------------------------------------------------------

sub source_string {
    my ($def) = @_;

    return $def->{type} eq 'cifs'
        ? "//$def->{server}/$def->{share}"
        : "$def->{server}:$def->{export}";
}

sub cred_path {
    my ($id) = @_;

    return "$CRED_DIR/$id.cred";
}

sub mount_options_string {
    my ($id, $def) = @_;

    my (@opts, %seen);
    my $push = sub {
        my ($opt) = @_;
        my ($key) = split(/=/, $opt, 2);
        return if $seen{$key}++;
        push @opts, $opt;
    };

    if ($def->{type} eq 'cifs') {
        if ((defined($def->{username}) && length($def->{username})) || defined($def->{password})) {
            $push->("credentials=" . cred_path($id));
        } else {
            # anonymous share, avoid mount.cifs prompting for a password
            $push->('guest');
        }
    }

    for my $p (split(/,/, ($def->{options} // ''))) {
        next if !length($p);
        $push->($p);
    }

    $push->('x-systemd.automount') if $def->{automount};
    $push->('_netdev')             if $def->{netdev};
    $push->('nofail')              if $def->{nofail};

    return join(',', @opts);
}

sub fstab_line {
    my ($id, $def) = @_;

    my $fstype = $def->{type} eq 'cifs' ? 'cifs' : 'nfs';
    return join(
        ' ',
        source_string($def),
        $def->{target},
        $fstype,
        mount_options_string($id, $def),
        '0',
        '0',
    );
}

sub read_fstab_lines {
    my $data = PVE::Tools::file_get_contents($FSTAB);
    return [ split(/\n/, $data, -1) ];
}

# build the new /etc/fstab content: everything the user wrote stays untouched,
# all plugin owned blocks are regenerated from the current config
sub render_fstab {
    my ($cfg) = @_;

    my $lines = read_fstab_lines();

    my @keep;
    my $in_block = 0;
    for my $line (@$lines) {
        if ($line =~ $MARK_BEGIN_RE) {
            $in_block = 1;
            next;
        }
        if ($line =~ $MARK_END_RE) {
            $in_block = 0;
            next;
        }
        next if $in_block;
        push @keep, $line;
    }
    pop @keep while @keep && $keep[-1] =~ /^\s*$/;

    my %by_target;
    for my $id (sort keys %{ $cfg->{mounts} }) {
        my $def = $cfg->{mounts}{$id};
        next if !$def->{target};
        $by_target{ $def->{target} } = $id;
    }

    for my $line (@keep) {
        next if $line =~ /^\s*#/ || $line !~ /\S/;
        my @f = split(/\s+/, $line);
        next if @f < 2;
        if (exists($by_target{ $f[1] })) {
            my $id = $by_target{ $f[1] };
            die "fstab 中已存在非托管条目把 $f[0] 挂载到 $f[1]，与插件配置 '$id' 冲突。"
                . "请先从 /etc/fstab 删除该行或在插件里换一个挂载目录。\n";
        }
    }

    my @out = @keep;
    push @out, '' if @out;

    for my $id (sort keys %{ $cfg->{mounts} }) {
        my $def = $cfg->{mounts}{$id};
        next if ($def->{enabled} // 1) == 0;
        push @out, "# >>> pve-nas-plugin: $id >>>";
        push @out, fstab_line($id, $def);
        push @out, '# <<< pve-nas-plugin';
    }

    return join("\n", @out) . "\n";
}

sub apply_fstab {
    my ($cfg) = @_;

    my $new = render_fstab($cfg);
    my $old = PVE::Tools::file_get_contents($FSTAB);
    return 0 if $new eq $old;

    make_path($BACKUP_DIR) if !-d $BACKUP_DIR;
    my $ts = strftime('%Y%m%d-%H%M%S', localtime);
    PVE::Tools::file_set_contents("$BACKUP_DIR/fstab.$ts.bak", $old, 0600);

    # targets must exist before validation, findmnt --verify requires them
    for my $id (sort keys %{ $cfg->{mounts} }) {
        my $def = $cfg->{mounts}{$id};
        next if ($def->{enabled} // 1) == 0;
        ensure_target_dir($def->{target});
    }

    my $tmp = "/tmp/.pve-nas-fstab.$$";
    PVE::Tools::file_set_contents($tmp, $new, 0644);
    my ($rc, $out, $err) = run_cmd(15, 'findmnt', '--verify', '--verbose', '--tab-file', $tmp);
    unlink $tmp;
    if ($rc != 0) {
        my $msg = join("\n", grep { length } ($err, $out)) || "exit $rc";
        die "fstab 校验失败，未写入任何修改：\n$msg\n";
    }

    PVE::Tools::file_set_contents($FSTAB, $new, 0644);
    run_cmd(20, 'systemctl', 'daemon-reload');
    return 1;
}

# ---------------------------------------------------------------------------
# SMB credentials
# ---------------------------------------------------------------------------

sub apply_credentials {
    my ($cfg) = @_;

    make_path($CRED_DIR) if !-d $CRED_DIR;
    chmod 0700, $CRED_DIR;

    my %want;
    for my $id (sort keys %{ $cfg->{mounts} }) {
        my $def = $cfg->{mounts}{$id};
        next if $def->{type} ne 'cifs';
        next if !defined($def->{username}) || !length($def->{username});

        $want{"$id.cred"} = 1;
        # NOTE: mount.cifs (cifs-utils) does not trim whitespace around the
        # value, so the file MUST use "key=value" without spaces.  With
        # "password = secret" the leading blank becomes part of the password
        # and the kernel mount fails with STATUS_LOGON_FAILURE (error 13),
        # even though smbclient -A (which does trim) works fine.
        my $content = '';
        if (defined($def->{username}) && length($def->{username})) {
            $content .= "username=$def->{username}\n";
            # always write a password line, otherwise mount.cifs prompts for one
            my $pw = defined($def->{password}) ? $def->{password} : '';
            $content .= "password=$pw\n";
            $content .= "domain=$def->{domain}\n" if defined($def->{domain}) && length($def->{domain});
        }

        my $file = cred_path($id);
        PVE::Tools::file_set_contents($file, $content, 0600);
        chmod 0600, $file;
    }

    if (opendir(my $dh, $CRED_DIR)) {
        for my $f (readdir($dh)) {
            next if $f !~ /\.cred$/;
            next if $want{$f};
            unlink "$CRED_DIR/$f";
        }
        closedir($dh);
    }
}

# ---------------------------------------------------------------------------
# runtime inspection
# ---------------------------------------------------------------------------

# returns { target => { source, fstype, options } }
sub mounted_targets {
    my %res;
    open(my $fh, '<', '/proc/mounts') or die "无法读取 /proc/mounts: $!\n";
    while (my $line = <$fh>) {
        chomp $line;
        my ($src, $target, $fstype, $opts) = split(/\s+/, $line);
        next if !defined($target);
        $res{ unescape_mount_path($target) } = {
            source  => unescape_mount_path($src // ''),
            fstype  => $fstype // '',
            options => unescape_mount_path($opts // ''),
        };
    }
    close($fh);
    return \%res;
}

sub target_usage {
    my ($target) = @_;

    my ($rc, $out) = run_cmd(5, 'df', '-P', '-B1', $target);
    return undef if $rc != 0;
    my @lines = split(/\n/, $out);
    return undef if @lines < 2;
    my @f = split(/\s+/, $lines[-1]);
    return undef if @f < 6 || $f[1] !~ /^\d+$/;
    return { size => int($f[1]), used => int($f[2]), avail => int($f[3]) };
}

# Check whether an already mounted target is still usable.  A NFS mount whose
# server rebooted stays listed in /proc/mounts but returns ESTALE ("Stale file
# handle") for every access; LXC then fails its pre-start hook with exit 116.
# Overridden in unit tests.
sub check_mount_health {
    my ($target) = @_;

    my ($rc, $out, $err) = run_cmd(8, 'stat', '-c', '%d', $target);
    return { ok => 1 } if $rc == 0;
    my $msg = join(' ', grep { length } ($err, $out));
    $msg =~ s/\s+/ /g;
    $msg =~ s/^\s+|\s+$//g;
    return { ok => 0, error => $msg || "exit $rc" };
}

# containers referencing a host path as bind mount
# all LXC config files: /etc/pve/lxc/<vmid>.conf and /etc/pve/nodes/<node>/lxc/<vmid>.conf
sub lxc_config_files {
    my @res;
    my @dirs = ($LXC_DIR);
    if (opendir(my $ndh, '/etc/pve/nodes')) {
        for my $node (sort readdir($ndh)) {
            next if $node =~ /^\./;
            push @dirs, "/etc/pve/nodes/$node/lxc";
        }
        closedir($ndh);
    }

    my %seen;
    for my $dir (@dirs) {
        next if !-d $dir;
        opendir(my $dh, $dir) or next;
        for my $file (sort readdir($dh)) {
            next if $file !~ /^(\d+)\.conf$/;
            my $vmid = int($1);
            next if $seen{$vmid}++;
            push @res, [ $vmid, "$dir/$file" ];
        }
        closedir($dh);
    }
    return \@res;
}

sub lxc_references {
    my ($target) = @_;

    my @res;
    for my $entry (@{ lxc_config_files() }) {
        my ($vmid, $path) = @$entry;
        my $data = eval { PVE::Tools::file_get_contents($path) };
        next if !defined($data);

        for my $line (split(/\n/, $data)) {
            next if $line !~ /^(mp\d+):\s*(.+)$/;
            my ($mp, $val) = ($1, $2);
            my ($src) = split(/,/, $val);
            $src //= '';
            next if index($src, $target) != 0;
            next if length($src) > length($target) && substr($src, length($target), 1) ne '/';

            my $status = 'unknown';
            my ($rc, $out) = run_cmd(5, 'pct', 'status', $vmid);
            $status = $1 if $rc == 0 && $out =~ /status:\s*(\S+)/;
            push @res, { vmid => $vmid, mp => $mp, source => $src, status => $status };
        }
    }
    return \@res;
}

# refresh the systemd drop-ins of containers after mount definitions changed
sub refresh_lxc_dependencies {
    my $ok = eval {
        require PVE::NasMount::LXC;
        PVE::NasMount::LXC::update_all_dependencies();
        1;
    };
    return $ok ? 1 : 0;
}

# ---------------------------------------------------------------------------
# discovery / connection tests
# ---------------------------------------------------------------------------

sub discover_nfs {
    my ($server) = @_;

    check_server($server);
    my ($rc, $out, $err) = run_cmd(15, 'showmount', '-e', $server);
    if ($rc != 0) {
        my $msg = $err || $out || "exit $rc";
        die "showmount -e $server 失败: $msg\n";
    }

    my @items;
    for my $line (split(/\n/, $out)) {
        next if $line !~ m{^\s*(/\S+)};
        push @items, { export => $1 };
    }
    return \@items;
}

sub nfs_option_version {
    my ($options) = @_;

    for my $p (split(/,/, $options // '')) {
        $p =~ s/^\s+|\s+$//g;
        return $1 if $p =~ /^vers=(\d+(?:\.\d+)?)$/;
    }
    return 'auto';
}

sub set_nfs_option_version {
    my ($options, $vers) = @_;

    my (@out, $done);
    for my $p (split(/,/, $options // '')) {
        $p =~ s/^\s+|\s+$//g;
        next if !length($p);
        if ($p =~ /^vers=/) {
            push @out, "vers=$vers" if !$done++;
            next;
        }
        push @out, $p;
    }
    unshift @out, "vers=$vers" if !$done;
    return join(',', @out);
}

sub nfs_export_variants {
    my ($export) = @_;

    my @out = ($export);
    my $alt;
    if ($export =~ m{^/export/(.+)$}) {
        # OMV / mergerfs NFSv4 pseudo root: /export/nvr -> /nvr
        $alt = "/$1";
    } elsif ($export !~ m{^/export(?:/|$)}) {
        # NFSv3 export behind OMV's /export prefix: /nvr -> /export/nvr
        $alt = "/export$export";
    }
    push @out, $alt if defined($alt) && $alt ne $export;
    return @out;
}

sub nfs_probe_candidates {
    my ($export, $options) = @_;

    my $vers = nfs_option_version($options);
    my @versions;
    if ($vers eq 'auto') {
        @versions = ('4.2', '3');
    } elsif ($vers =~ /^4(?:\.|$)/) {
        @versions = ($vers, '3');
    } else {
        @versions = ($vers);
    }
    my @exports = nfs_export_variants($export);
    my @cands;
    for my $v (@versions) {
        for my $e (@exports) {
            push @cands, [ $v, $e ];
        }
    }
    return \@cands;
}

# Probe one (protocol version, export path) pair by mounting it read-only on
# a temporary directory and unmounting it again.  Overridden in unit tests.
sub probe_nfs_mount {
    my ($server, $export, $vers) = @_;

    my $dir = "/tmp/.pve-nas-probe-$$-" . int(rand(1000000));
    if (!eval { make_path($dir, { mode => 0755 }); 1 } || !-d $dir) {
        return { ok => 0, fatal => 1, error => "无法创建探测目录 $dir" };
    }
    my $opts =
        $vers eq '3'
        ? 'vers=3,ro,soft,timeo=15,retrans=2,nolock'
        : "vers=$vers,ro,soft,timeo=15,retrans=2";
    my ($rc, $out, $err) =
        run_cmd(12, 'mount', '-t', 'nfs', '-o', $opts, "$server:$export", $dir);
    if ($rc == 0) {
        my ($urc) = run_cmd(10, 'umount', $dir);
        run_cmd(5, 'umount', '-l', $dir) if $urc != 0;
        rmdir $dir;
        return { ok => 1 };
    }
    rmdir $dir;
    my $msg = join(' ', grep { length } ($err, $out));
    $msg =~ s/\s+/ /g;
    $msg =~ s/^\s+|\s+$//g;
    # A missing path for this version is expected while trying candidates;
    # timeouts / unreachable servers / auth errors stop probing immediately.
    my $missing =
        ($msg =~ /No such file or directory|not exported|export.*not found|access denied by server|Permission denied|wrong fs type/i)
        ? 1
        : 0;
    return { ok => 0, fatal => $missing ? 0 : 1, error => $msg || "exit $rc" };
}

# Try configured (version, export) first, then NFSv4/NFSv3 export-path
# variants (normal NFS and OMV/mergerfs exports).  Returns the first working
# combination or the last error.
sub resolve_nfs_mount {
    my ($server, $export, $options) = @_;

    check_server($server);
    $export  = check_export($export // '');
    $options = check_options($options // '');
    my $cands = nfs_probe_candidates($export, $options);
    my $last_err = '';
    for my $c (@$cands) {
        my ($vers, $exp) = @$c;
        my $r = probe_nfs_mount($server, $exp, $vers);
        if ($r->{ok}) {
            my $new_opts = set_nfs_option_version($options, $vers);
            my $changed  = ($exp ne $export || $new_opts ne $options) ? 1 : 0;
            return {
                ok      => 1,
                changed => $changed,
                export  => $exp,
                options => $new_opts,
                vers    => $vers,
                message => "已自动识别 NFS：导出 $exp（NFS $vers）",
            };
        }
        $last_err = $r->{error} // '挂载失败';
        last if $r->{fatal};
    }
    return { ok => 0, changed => 0, error => $last_err || '没有可用的 NFS 导出' };
}

sub smb_list {
    my ($server, $user, $pass, $domain) = @_;

    check_server($server);
    my @cmd = ('smbclient', '-L', "//$server", '-g');
    my $cred;

    if (defined($user) && length($user)) {
        $cred = "/tmp/.pve-nas-smb-$$-" . int(rand(1000000));
        my $content = 'username=' . check_cred_value('用户名', $user) . "\n";
        $content .= 'password=' . check_cred_value('密码', $pass // '') . "\n";
        $content .= 'domain=' . check_cred_value('域', $domain) . "\n"
            if defined($domain) && length($domain);
        PVE::Tools::file_set_contents($cred, $content, 0600);
        push @cmd, '-A', $cred;
    } else {
        push @cmd, '-N';
    }

    my ($rc, $out, $err) = run_cmd(20, @cmd);
    unlink $cred if defined($cred);

    if ($rc != 0) {
        my $msg = $err || $out || "exit $rc";
        $msg =~ s/\s+/ /g;
        die "连接 SMB 服务器 //$server 失败: $msg\n";
    }

    my @shares;
    for my $line (split(/\n/, $out)) {
        next if $line !~ /^Disk\|([^|]+)\|/;
        my $name = $1;
        next if $name eq 'IPC$';
        push @shares, { share => $name };
    }
    return \@shares;
}

# test connectivity / credentials without saving anything
sub test_connection {
    my ($params) = @_;

    my $type = $params->{type} // 'nfs';
    my $server = check_server($params->{server} // '');

    if ($type eq 'nfs') {
        my ($items, $list_err);
        if (!eval { $items = discover_nfs($server); 1 }) {
            $list_err = $@ || "showmount -e $server 失败\n";
            $items = [];
        }
        my $export = $params->{export};
        if (defined($export) && length($export)) {
            $export = check_export($export);
            my $options = $params->{options};
            $options = $DEFAULT_NFS_OPTIONS if !defined($options) || !length($options);
            $options = check_options($options);
            my $det = resolve_nfs_mount($server, $export, $options);
            if ($det->{ok}) {
                my $msg =
                    $det->{changed}
                    ? "连接成功，$det->{message}"
                    : "连接成功，NFS $det->{vers} 可挂载导出 $det->{export}";
                my $res = { ok => 1, type => 'nfs', items => $items, message => $msg };
                if ($det->{changed}) {
                    $res->{detected} = {
                        export  => $det->{export},
                        options => $det->{options},
                        vers    => $det->{vers},
                        message => $det->{message},
                    };
                }
                return $res;
            }
            return {
                ok      => 0,
                type    => 'nfs',
                items   => $items,
                message => "连接成功，但无法挂载导出 $export: $det->{error}",
            };
        }
        die $list_err if defined($list_err);
        return {
            ok      => (@$items ? 1 : 0),
            type    => 'nfs',
            items   => $items,
            message => (@$items ? "连接成功" : "连接成功，但没有发现任何导出路径"),
        };
    } elsif ($type eq 'cifs') {
        my $shares = smb_list($server, $params->{username}, $params->{password}, $params->{domain});
        my $share = $params->{share};
        if (defined($share) && length($share)) {
            my $found = (grep { $_->{share} eq $share } @$shares) ? 1 : 0;
            return {
                ok      => $found,
                type    => 'cifs',
                items   => $shares,
                message => $found
                    ? "认证成功，共享 $share 存在"
                    : "认证成功，但没有找到共享 $share",
            };
        }
        return { ok => 1, type => 'cifs', items => $shares, message => "认证成功" };
    }
    die "不支持的类型 '$type'\n";
}

# ---------------------------------------------------------------------------
# mount / unmount
# ---------------------------------------------------------------------------

sub ensure_target_dir {
    my ($target) = @_;

    return if -d $target;
    die "$target 已存在但不是目录\n" if -e $target;

    my $err;
    make_path($target, { mode => 0755, error => \$err });
    if ($err && @$err) {
        my @msgs;
        for my $e (@$err) {
            push @msgs, map { "$_: $e->{$_}" } sort keys %$e;
        }
        die "无法创建挂载目录 $target: " . join('; ', @msgs) . "\n";
    }
    die "无法创建挂载目录 $target\n" if !-d $target;
}

# Unmount a stale/unresponsive managed mount and mount it again from fstab.
# Returns { ok => 1, changed => 1, message => ... } or { ok => 0, error => ... }.
sub recover_stale_mount {
    my ($id, $def, $cfg) = @_;

    my $target = $def->{target};
    my $mounted = mounted_targets();
    my $cur = $mounted->{$target};
    return { ok => 0, error => "目标 $target 未处于挂载状态" } if !$cur;
    my $want = source_string($def);
    if (($cur->{source} // '') ne $want) {
        return { ok => 0, error => "目标 $target 当前挂载的是 $cur->{source}，不是插件管理的 $want" };
    }

    my ($rc, $out, $err) = run_cmd(20, 'umount', $target);
    if ($rc != 0) {
        my ($lrc, $lout, $lerr) = run_cmd(20, 'umount', '-l', $target);
        if ($lrc != 0) {
            my $msg = $lerr || $lout || $err || $out || "exit $rc";
            $msg =~ s/\s+/ /g;
            return { ok => 0, error => "无法卸载失效挂载 $target: $msg" };
        }
    }
    my $after = mounted_targets();
    if ($after->{$target}) {
        return { ok => 0, error => "失效挂载 $target 仍未卸载" };
    }

    apply_credentials($cfg) if ref($cfg) eq 'HASH' && ref($cfg->{mounts}) eq 'HASH';
    my ($mrc, $mout, $merr) = run_cmd(90, 'mount', $target);
    if ($mrc != 0) {
        my $msg = $merr || $mout || "exit $mrc";
        $msg =~ s/\s+/ /g;
        return { ok => 0, error => $msg };
    }
    return { ok => 1, changed => 1, message => "检测到失效挂载，已重新挂载 $target" };
}

sub mount_mount {
    my ($id, $cfg) = @_;

    $cfg //= load_config();
    my $def = $cfg->{mounts}{$id} or die "挂载点 '$id' 不存在\n";
    my $target = $def->{target};

    # make sure credential files are up to date before mounting
    apply_credentials($cfg);

    ensure_target_dir($target);

    my $mounted = mounted_targets();
    my $want = source_string($def);
    if (my $cur = $mounted->{$target}) {
        if (($cur->{source} // '') eq $want) {
            my $health = check_mount_health($target);
            if ($health->{ok}) {
                clear_mount_state($id);
                return { id => $id, mounted => 1, changed => 0 };
            }
            my $rec = recover_stale_mount($id, $def, $cfg);
            if ($rec->{ok}) {
                clear_mount_state($id);
                return {
                    id        => $id,
                    mounted   => 1,
                    changed   => 1,
                    recovered => 1,
                    message   => $rec->{message},
                };
            }
            die "挂载 $target 已失效（$health->{error}），自动重新挂载失败: $rec->{error}\n";
        }
        die "目标 $target 当前挂载的是 $cur->{source}，与配置的 $want 不一致，请先卸载\n";
    }

    my ($rc, $out, $err) = run_cmd(90, 'mount', $target);
    if ($rc != 0 && ($def->{type} // '') eq 'nfs') {
        my $msg0 = join(' ', grep { length } ($err, $out));
        if ($msg0 =~ /No such file or directory|not exported|export.*not found/i) {
            # Existing entry created before auto-detection: resolve and persist
            # the working (version, export) pair, then retry the mount.
            my $det = eval { resolve_nfs_mount($def->{server}, $def->{export}, $def->{options}) };
            if ($det && $det->{ok} && $det->{changed}) {
                my $new_def = { %$def, export => $det->{export}, options => $det->{options} };
                my $new_cfg = {
                    version => $cfg->{version} // 1,
                    mounts  => { %{ $cfg->{mounts} }, $id => $new_def },
                };
                my $saved = eval {
                    apply_fstab($new_cfg);
                    save_config($new_cfg);
                    1;
                };
                if ($saved) {
                    $cfg->{mounts}{$id} = $new_def;
                    $def = $new_def;
                    ($rc, $out, $err) = run_cmd(90, 'mount', $target);
                    if ($rc == 0) {
                        clear_mount_state($id);
                        return {
                            id      => $id,
                            mounted => 1,
                            changed => 1,
                            detected => {
                                export  => $def->{export},
                                options => $def->{options},
                                message => $det->{message},
                            },
                        };
                    }
                }
            }
        }
    }
    if ($rc != 0) {
        my $msg = $err || $out || "exit $rc";
        $msg =~ s/\s+/ /g;
        die "挂载 $target 失败: $msg\n";
    }

    clear_mount_state($id);
    return { id => $id, mounted => 1, changed => 1 };
}

sub unmount_mount {
    my ($id) = @_;

    my $cfg = load_config();
    my $def = $cfg->{mounts}{$id} or die "挂载点 '$id' 不存在\n";
    my $target = $def->{target};

    my $mounted = mounted_targets();
    my $cur = $mounted->{$target};
    return { id => $id, mounted => 0, changed => 0 } if !$cur;

    my $want = source_string($def);
    if ($cur->{source} ne $want) {
        die "目标 $target 当前挂载的是 $cur->{source}，不是插件管理的 $want，拒绝卸载\n";
    }

    my ($rc, $out, $err) = run_cmd(30, 'umount', $target);
    if ($rc != 0) {
        my $msg = $err || $out || "exit $rc";
        $msg =~ s/\s+/ /g;
        die "卸载 $target 失败: $msg\n";
    }

    set_mount_paused($id, 1);
    return { id => $id, mounted => 0, changed => 1 };
}

# ---------------------------------------------------------------------------
# high level operations
# ---------------------------------------------------------------------------

sub apply_all {
    my ($cfg) = @_;

    $cfg //= load_config();
    apply_credentials($cfg);
    return apply_fstab($cfg);
}

sub list_mounts {
    my $cfg = load_config();
    my $mounted = mounted_targets();
    my $state = load_state();

    my @res;
    for my $id (sort keys %{ $cfg->{mounts} }) {
        my $def = $cfg->{mounts}{$id};

        my %item = %$def;
        delete $item{password};

        $item{id} = $id;
        $item{has_password} = (defined($def->{password}) && length($def->{password})) ? 1 : 0;
        $item{source_expected} = source_string($def);
        if ($item{pve_storage}) {
            $item{storage_id} =
                eval { PVE::NasMount::PVEStorage::storage_id_for($id, $def) } // $id;
        }

        my $cur = $mounted->{ $def->{target} };
        if ($cur) {
            $item{mounted} = 1;
            $item{source} = $cur->{source};
            $item{fstype} = $cur->{fstype};
            $item{mount_options} = $cur->{options};
            $item{source_matches} = ($cur->{source} eq $item{source_expected}) ? 1 : 0;
            my $u = target_usage($def->{target});
            if ($u) {
                $item{size} = $u->{size};
                $item{used} = $u->{used};
                $item{avail} = $u->{avail};
            }
        } else {
            $item{mounted} = 0;
        }

        my $st = $state->{$id} || {};
        $item{paused} = $st->{paused} ? 1 : 0;
        $item{retry_attempts} = $st->{attempts} // 0;
        $item{gaveup} = $st->{gaveup} ? 1 : 0;
        $item{last_error} = $st->{last_error} if defined($st->{last_error});
        $item{next_retry} = $st->{next} if $st->{next};

        push @res, \%item;
    }
    return \@res;
}

sub update_mount {
    my ($id, $params) = @_;

    check_id($id);
    $params //= {};

    my $old_cfg = load_config();
    my $old = $old_cfg->{mounts}{$id};
    my $is_new = $old ? 0 : 1;

    my %cand;
    if ($old) {
        %cand = %$old;
    } else {
        $cand{type} = 'nfs';
    }
    for my $k (qw(type server export share target options comment storage_id storage_content storage_path)) {
        next if !exists($params->{$k});
        if (defined($params->{$k})) { $cand{$k} = $params->{$k}; } else { delete $cand{$k}; }
    }
    for my $k (qw(enabled netdev nofail automount pve_storage storage_shared)) {
        $cand{$k} = $params->{$k} ? 1 : 0 if exists($params->{$k});
    }
    for my $k (qw(username domain)) {
        next if !exists($params->{$k});
        if (defined($params->{$k}) && length($params->{$k})) { $cand{$k} = $params->{$k}; } else { delete $cand{$k}; }
    }
    # an empty password field means "keep the stored password"
    if (exists($params->{password}) && defined($params->{password}) && length($params->{password})) {
        $cand{password} = $params->{password};
    }

    my $retry = $cand{retry};
    $retry = {} if ref($retry) ne 'HASH';
    $retry->{enabled} = $params->{retry_enabled} ? 1 : 0 if exists($params->{retry_enabled});
    $retry->{interval} = int($params->{retry_interval}) if exists($params->{retry_interval}) && defined($params->{retry_interval});
    $retry->{max} = int($params->{retry_max}) if exists($params->{retry_max}) && defined($params->{retry_max});
    $cand{retry} = $retry;

    my $def = normalize_mount($id, \%cand, $old);

    # changing type away from cifs drops stored credentials
    if ($def->{type} eq 'nfs') {
        delete $def->{username};
        delete $def->{password};
        delete $def->{domain};
        delete $def->{share};
    } else {
        delete $def->{export};
    }

    # NFS auto-detection: support ordinary exports as well as OMV/mergerfs
    # exports whose NFSv4 path differs from the NFSv3 /export/... path (or
    # which only speak NFSv3).  A reachable server is probed with a temporary
    # read-only mount; when nothing works the definition is saved unchanged.
    my $auto_detect_msg;
    if ($def->{type} eq 'nfs' && $def->{enabled}) {
        my $det = eval { resolve_nfs_mount($def->{server}, $def->{export}, $def->{options}) };
        if ($det && $det->{ok} && $det->{changed}) {
            $def->{export}  = $det->{export};
            $def->{options} = $det->{options};
            $auto_detect_msg = $det->{message};
        }
    }

    # changing the target while the old target is mounted: free it first
    if ($old && $old->{target} && $old->{target} ne $def->{target}) {
        my $mounted = mounted_targets();
        if ($mounted->{ $old->{target} }) {
            my $refs = lxc_references($old->{target});
            if (@$refs) {
                my $list = join(', ', map { "CT $_->{vmid}" } @$refs);
                die "旧挂载目录 $old->{target} 被容器引用（$list），请先移除容器内的挂载点\n";
            }
            my ($rc, $out, $err) = run_cmd(30, 'umount', $old->{target});
            if ($rc != 0) {
                my $msg = $err || $out || "exit $rc";
                die "旧挂载目录 $old->{target} 无法卸载: $msg\n";
            }
        }
    }

    my $new_cfg = {
        version => $old_cfg->{version} // 1,
        mounts  => { %{ $old_cfg->{mounts} }, $id => $def },
    };

    # render fstab / credentials first; restore old state on any failure
    my $ok = eval {
        apply_credentials($new_cfg);
        apply_fstab($new_cfg);
        1;
    };
    if (!$ok) {
        my $e = $@ || "unknown error\n";
        eval {
            apply_credentials($old_cfg);
            apply_fstab($old_cfg);
        };
        die $e;
    }
    save_config($new_cfg);

    clear_mount_state($id);
    refresh_lxc_dependencies();

    my $result = {
        id      => $id,
        created => $is_new ? 1 : 0,
        changed => 1,
        mounted => 0,
    };

    # keep /etc/pve/storage.cfg in sync (optional "register as PVE storage")
    my $sres = eval { PVE::NasMount::PVEStorage::sync($old, $def, $id) };
    if ($@) {
        my $e = $@;
        $e =~ s/\s+$//;
        $result->{warning} = $e;
    } elsif ($sres) {
        $result->{storage_id} = $sres->{storage} if $sres->{storage};
        $result->{warning} = $sres->{warning} if $sres->{warning};
    }

    # if the target currently carries a different source (server / export / share
    # changed), free it first so the new definition can be mounted
    my $warn;
    my $mounted = mounted_targets();
    if (my $cur = $mounted->{ $def->{target} }) {
        my $want = source_string($def);
        if ($cur->{source} ne $want) {
            my ($rc, $out, $err) = run_cmd(30, 'umount', $def->{target});
            if ($rc != 0) {
                my $msg = $err || $out || "exit $rc";
                $msg =~ s/\s+/ /g;
                $warn = "目标 $def->{target} 仍挂载着旧来源 $cur->{source}，无法切换到新配置: $msg";
            }
        }
    }

    if ($def->{enabled}) {
        if (defined $warn) {
            $result->{warning} =
                defined($result->{warning}) ? "$result->{warning}; $warn" : $warn;
        } else {
            my $mres = eval { mount_mount($id, $new_cfg) };
            if ($@) {
                my $e = $@;
                $e =~ s/\s+$//;
                $result->{warning} =
                    defined($result->{warning}) ? "$result->{warning}; $e" : $e;
            } else {
                $result->{mounted} = 1;
            }
        }
    }

    if (defined $auto_detect_msg) {
        $result->{detected} = {
            export  => $def->{export},
            options => $def->{options},
            message => $auto_detect_msg,
        };
        $result->{warning} =
            defined($result->{warning}) ? "$auto_detect_msg; $result->{warning}" : $auto_detect_msg;
    }

    return $result;
}

sub delete_mount {
    my ($id) = @_;

    check_id($id);
    my $old_cfg = load_config();
    my $def = $old_cfg->{mounts}{$id} or die "挂载点 '$id' 不存在\n";

    my $mounted = mounted_targets();
    if ($mounted->{ $def->{target} }) {
        die "挂载点 $id 的目标 $def->{target} 仍处于挂载状态，请先卸载\n";
    }

    my $refs = lxc_references($def->{target});
    if (@$refs) {
        my $list = join(', ', map { "CT $_->{vmid}($_->{mp})" } @$refs);
        die "挂载目录 $def->{target} 仍被容器引用: $list，请先移除这些挂载点\n";
    }

    # remove the PVE storage entry that was created for this mount
    my $sres;
    if ($def->{pve_storage}) {
        my $ok = eval { $sres = PVE::NasMount::PVEStorage::sync($def, undef, $id); 1 };
        if (!$ok) {
            my $e = $@;
            $e =~ s/\s+$//;
            die "删除关联的 PVE 存储失败: $e\n";
        }
    }

    my $new_cfg = {
        version => $old_cfg->{version} // 1,
        mounts  => { %{ $old_cfg->{mounts} } },
    };
    delete $new_cfg->{mounts}{$id};

    my $ok = eval {
        apply_credentials($new_cfg);
        apply_fstab($new_cfg);
        1;
    };
    if (!$ok) {
        my $e = $@ || "unknown error\n";
        eval {
            apply_credentials($old_cfg);
            apply_fstab($old_cfg);
        };
        die $e;
    }
    save_config($new_cfg);
    clear_mount_state($id);
    refresh_lxc_dependencies();

    my $res = { id => $id, deleted => 1 };
    if ($sres) {
        $res->{storage_id} = $sres->{removed} if $sres->{removed};
        $res->{warning} = $sres->{warning} if $sres->{warning};
    }
    return $res;
}

# ---------------------------------------------------------------------------
# retry logic (called from systemd timer)
# ---------------------------------------------------------------------------

sub reconcile {
    my $cfg = load_config();
    my $state = load_state();
    my $mounted = mounted_targets();
    my @log;
    my $state_changed = 0;

    for my $id (sort keys %{ $cfg->{mounts} }) {
        my $def = $cfg->{mounts}{$id};
        next if ($def->{enabled} // 1) == 0;

        my $retry = $def->{retry} || {};
        next if defined($retry->{enabled}) && !$retry->{enabled};

        my $target = $def->{target};
        my $st = $state->{$id} ||= {};

        if ($mounted->{$target}) {
            my $cur = $mounted->{$target};
            my $want = source_string($def);
            if (($cur->{source} // '') eq $want) {
                my $health = check_mount_health($target);
                if (!$health->{ok}) {
                    my $now = now();
                    next if $st->{next} && $now < $st->{next};
                    my $rec = recover_stale_mount($id, $def, $cfg);
                    if ($rec->{ok}) {
                        delete $state->{$id};
                        $state_changed = 1;
                        push @log, "$id: $rec->{message}";
                        next;
                    }
                    my $msg = $rec->{error} || '重新挂载失败';
                    $msg =~ s/\s+/ /g;
                    $st->{attempts} = ($st->{attempts} // 0) + 1;
                    $st->{last_try} = $now;
                    $st->{last_error} = $msg;
                    my $interval = int($retry->{interval} // 30);
                    $interval = 5 if $interval < 5;
                    my $delay = $interval * (2**($st->{attempts} - 1));
                    $delay = $MAX_RETRY_DELAY if $delay > $MAX_RETRY_DELAY;
                    $st->{next} = $now + $delay;
                    my $max = int($retry->{max} // 0);
                    if ($max > 0 && $st->{attempts} >= $max) {
                        $st->{gaveup} = 1;
                        push @log,
                            "$id: mount $target failed ($msg); giving up after $st->{attempts} attempts";
                    } else {
                        push @log,
                            "$id: mount $target failed ($msg); attempt $st->{attempts}, next retry in ${delay}s";
                    }
                    $state_changed = 1;
                    next;
                }
            }
            if (keys %$st) {
                delete $state->{$id};
                $state_changed = 1;
            }
            next;
        }

        next if $st->{paused};
        next if $st->{gaveup};

        my $now = now();
        next if $st->{next} && $now < $st->{next};

        my ($rc, $out, $err) = run_cmd(90, 'mount', $target);
        if ($rc != 0 && ($def->{type} // '') eq 'nfs') {
            my $msg0 = join(' ', grep { length } ($err, $out));
            if ($msg0 =~ /No such file or directory|not exported|export.*not found/i) {
                my $det = eval { resolve_nfs_mount($def->{server}, $def->{export}, $def->{options}) };
                if ($det && $det->{ok} && $det->{changed}) {
                    my $new_def = { %$def, export => $det->{export}, options => $det->{options} };
                    my $new_cfg = {
                        version => $cfg->{version} // 1,
                        mounts  => { %{ $cfg->{mounts} }, $id => $new_def },
                    };
                    if (eval { apply_fstab($new_cfg); save_config($new_cfg); 1 }) {
                        $cfg->{mounts}{$id} = $new_def;
                        $def = $new_def;
                        ($rc, $out, $err) = run_cmd(90, 'mount', $target);
                        if ($rc == 0) {
                            delete $state->{$id};
                            $state_changed = 1;
                            push @log, "$id: $det->{message}; mounted $target";
                            next;
                        }
                    }
                }
            }
        }
        $state_changed = 1;

        if ($rc == 0) {
            delete $state->{$id};
            push @log, "$id: mounted $target";
            next;
        }

        my $msg = $err || $out || "exit $rc";
        $msg =~ s/\s+/ /g;
        $st->{attempts} = ($st->{attempts} // 0) + 1;
        $st->{last_try} = $now;
        $st->{last_error} = $msg;

        my $interval = int($retry->{interval} // 30);
        $interval = 5 if $interval < 5;
        my $delay = $interval * (2**($st->{attempts} - 1));
        $delay = $MAX_RETRY_DELAY if $delay > $MAX_RETRY_DELAY;
        $st->{next} = $now + $delay;

        my $max = int($retry->{max} // 0);
        if ($max > 0 && $st->{attempts} >= $max) {
            $st->{gaveup} = 1;
            push @log, "$id: mount $target failed ($msg); giving up after $st->{attempts} attempts";
        } else {
            push @log, "$id: mount $target failed ($msg); attempt $st->{attempts}, next retry in ${delay}s";
        }
    }

    save_state($state) if $state_changed;
    return \@log;
}

1;

__END__

=encoding utf-8

=head1 NAME

PVE::NasMount - NFS/SMB mount management for Proxmox VE

=head1 DESCRIPTION

Core library of the pve-nas-mount plugin. See the API module
C<PVE::API2::NasMount> and the C<pve-nas> CLI.

=cut
