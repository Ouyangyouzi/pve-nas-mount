package PVE::API2::NasMount;

# PVE::API2::NasMount - REST API for the pve-nas-mount plugin
#
# Mounted below /api2/json/nas/{node}/... (registered as subclass in
# PVE::API2 with path "nas").
#
# This file is part of pve-nas-mount, licensed under AGPL-3.0-or-later.

use strict;
use warnings;
use utf8;

use PVE::JSONSchema qw(get_standard_option);
use PVE::RESTHandler;
use PVE::NasMount;
use PVE::NasMount::LXC;
use PVE::NasMount::QEMU;

use base qw(PVE::RESTHandler);

my $node_option = get_standard_option('pve-node');
my $vmid_option = get_standard_option('pve-vmid');

my $READ_PERM  = { check => ['perm', '/nodes/{node}', ['Sys.Audit', 'Sys.Modify']] };
my $WRITE_PERM = { check => ['perm', '/nodes/{node}', ['Sys.Modify']] };

my $id_prop = {
    type        => 'string',
    pattern     => '[a-z][a-z0-9_-]{0,20}',
    description => "Mount identifier (lower case letter, digits, '_' and '-', max 21 chars).",
    optional    => 1,
};

my $mount_props = {
    node    => $node_option,
    id      => $id_prop,
    type    => { type => 'string', enum => ['nfs', 'cifs'], optional => 1 },
    server  => { type => 'string', optional => 1 },
    export  => { type => 'string', optional => 1 },
    share   => { type => 'string', optional => 1 },
    target  => { type => 'string', optional => 1 },
    options => { type => 'string', optional => 1 },
    comment => { type => 'string', optional => 1 },
    enabled => { type => 'boolean', optional => 1 },
    netdev  => { type => 'boolean', optional => 1 },
    nofail  => { type => 'boolean', optional => 1 },

    automount => { type => 'boolean', optional => 1 },
    username  => { type => 'string', optional => 1 },
    password  => { type => 'string', optional => 1 },
    domain    => { type => 'string', optional => 1 },

    retry_enabled  => { type => 'boolean', optional => 1 },
    retry_interval => { type => 'integer', minimum => 5, maximum => 3600, optional => 1 },
    retry_max      => { type => 'integer', minimum => 0, maximum => 1000, optional => 1 },

    pve_storage     => { type => 'boolean', optional => 1 },
    storage_id      => { type => 'string', optional => 1 },
    storage_content => { type => 'string', optional => 1 },
    storage_path    => { type => 'string', optional => 1 },
    storage_shared  => { type => 'boolean', optional => 1 },
};

my $create_props = {
    %$mount_props,
    id => { %$id_prop, optional => 0 },
};

my @mount_param_keys = qw(
    type server export share target options comment enabled netdev nofail automount
    username password domain retry_enabled retry_interval retry_max
    pve_storage storage_id storage_content storage_path storage_shared
);

sub extract_mount_params {
    my ($param) = @_;

    my %res;
    for my $k (@mount_param_keys) {
        $res{$k} = $param->{$k} if exists($param->{$k});
    }
    return \%res;
}

sub error_result {
    my ($e) = @_;

    $e = $@ || $e || "unknown error\n";
    $e =~ s/\s+$//;
    return $e;
}

__PACKAGE__->register_method({
    name        => 'index',
    path        => '{node}/mounts',
    method      => 'GET',
    description => "List configured NFS/SMB mounts, including runtime state.",
    protected   => 1,
    permissions => $READ_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => { node => $node_option },
    },
    returns => { type => 'array', items => { type => 'object' } },
    code    => sub {
        my ($param) = @_;
        return PVE::NasMount::list_mounts();
    },
});

__PACKAGE__->register_method({
    name        => 'create',
    path        => '{node}/mounts',
    method      => 'POST',
    description => "Create a NFS/SMB mount definition, write it to /etc/fstab and mount it.",
    protected   => 1,
    permissions => $WRITE_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => $create_props,
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;

        my $id = $param->{id};
        die "缺少挂载点 ID（id）\n" if !defined($id) || !length($id);

        my $cfg = PVE::NasMount::load_config();
        die "挂载点 '$id' 已存在，请使用 PUT 修改\n" if $cfg->{mounts}{$id};

        return PVE::NasMount::update_mount($id, extract_mount_params($param));
    },
});

__PACKAGE__->register_method({
    name        => 'update',
    path        => '{node}/mounts/{id}',
    method      => 'PUT',
    description => "Update a NFS/SMB mount definition and apply the change.",
    protected   => 1,
    permissions => $WRITE_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => $mount_props,
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;

        my $id = $param->{id};
        die "缺少挂载点 ID（id）\n" if !defined($id) || !length($id);

        my $cfg = PVE::NasMount::load_config();
        die "挂载点 '$id' 不存在\n" if !$cfg->{mounts}{$id};

        return PVE::NasMount::update_mount($id, extract_mount_params($param));
    },
});

__PACKAGE__->register_method({
    name        => 'delete',
    path        => '{node}/mounts/{id}',
    method      => 'DELETE',
    description => "Remove a NFS/SMB mount definition (must be unmounted first).",
    protected   => 1,
    permissions => $WRITE_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => { node => $node_option, id => $id_prop },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;
        return PVE::NasMount::delete_mount($param->{id});
    },
});

__PACKAGE__->register_method({
    name        => 'mount',
    path        => '{node}/mounts/{id}/mount',
    method      => 'POST',
    description => "Mount a configured entry now (also clears a previous manual unmount / pause).",
    protected   => 1,
    permissions => $WRITE_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => { node => $node_option, id => $id_prop },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;
        return PVE::NasMount::mount_mount($param->{id});
    },
});

__PACKAGE__->register_method({
    name        => 'unmount',
    path        => '{node}/mounts/{id}/unmount',
    method      => 'POST',
    description => "Unmount a managed entry now and pause automatic retries until it is mounted again.",
    protected   => 1,
    permissions => $WRITE_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => { node => $node_option, id => $id_prop },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;
        return PVE::NasMount::unmount_mount($param->{id});
    },
});

__PACKAGE__->register_method({
    name        => 'discover',
    path        => '{node}/discover',
    method      => 'POST',
    description => "List NFS exports or SMB shares available on a server.",
    protected   => 1,
    permissions => $READ_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => {
            node     => $node_option,
            type     => { type => 'string', enum => ['nfs', 'cifs'], optional => 1 },
            server   => { type => 'string' },
            username => { type => 'string', optional => 1 },
            password => { type => 'string', optional => 1 },
            domain   => { type => 'string', optional => 1 },
        },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;

        my $type = $param->{type} // 'nfs';
        my $res = eval {
            my $items;
            if ($type eq 'cifs') {
                $items = PVE::NasMount::smb_list(
                    $param->{server}, $param->{username}, $param->{password}, $param->{domain},
                );
            } else {
                $items = PVE::NasMount::discover_nfs($param->{server});
            }
            { ok => 1, type => $type, items => $items, message => "ok" };
        };
        if ($@) {
            return { ok => 0, type => $type, items => [], message => error_result($@) };
        }
        return $res;
    },
});

__PACKAGE__->register_method({
    name        => 'test',
    path        => '{node}/test',
    method      => 'POST',
    description => "Test connectivity and credentials without changing the configuration.",
    protected   => 1,
    permissions => $READ_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => {
            node     => $node_option,
            id       => $id_prop,
            type     => { type => 'string', enum => ['nfs', 'cifs'], optional => 1 },
            server   => { type => 'string' },
            export   => { type => 'string', optional => 1 },
            options  => { type => 'string', optional => 1 },
            share    => { type => 'string', optional => 1 },
            username => { type => 'string', optional => 1 },
            password => { type => 'string', optional => 1 },
            domain   => { type => 'string', optional => 1 },
        },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;

        my %p = (
            type     => $param->{type} // 'nfs',
            server   => $param->{server},
            export   => $param->{export},
            options  => $param->{options},
            share    => $param->{share},
            username => $param->{username},
            password => $param->{password},
            domain   => $param->{domain},
        );

        # when editing an existing entry, empty password / username reuse the stored values
        if (defined($param->{id}) && $param->{id} =~ /^[a-z][a-z0-9_-]{0,20}$/) {
            my $cfg = PVE::NasMount::load_config();
            if (my $old = $cfg->{mounts}{ $param->{id} }) {
                $p{username} = $old->{username}
                    if (!defined($p{username}) || !length($p{username})) && defined($old->{username});
                $p{password} = $old->{password}
                    if (!defined($p{password}) || !length($p{password})) && defined($old->{password});
                $p{domain} = $old->{domain}
                    if (!defined($p{domain}) || !length($p{domain})) && defined($old->{domain});
            }
        }

        my $res = eval { PVE::NasMount::test_connection(\%p) };
        if ($@) {
            return { ok => 0, type => $p{type}, items => [], message => error_result($@) };
        }
        return $res;
    },
});

__PACKAGE__->register_method({
    name        => 'reconcile',
    path        => '{node}/reconcile',
    method      => 'POST',
    description => "Run one automatic retry pass for all enabled mounts now.",
    protected   => 1,
    permissions => $WRITE_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => { node => $node_option },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;
        my $log = PVE::NasMount::reconcile();
        return { log => $log };
    },
});

__PACKAGE__->register_method({
    name        => 'lxc_mountpoints',
    path        => '{node}/lxc/{vmid}/mountpoints',
    method      => 'GET',
    description => "List mount points of a container, marking those backed by a managed NAS mount.",
    protected   => 1,
    permissions => $READ_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => { node => $node_option, vmid => $vmid_option },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;
        return PVE::NasMount::LXC::list_mountpoints($param->{vmid});
    },
});

__PACKAGE__->register_method({
    name        => 'lxc_add_mountpoint',
    path        => '{node}/lxc/{vmid}/mountpoints',
    method      => 'POST',
    description => "Add or replace a bind mount point (mpN) that maps a host path (or managed NAS mount) into a container.",
    protected   => 1,
    permissions => $WRITE_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => {
            node   => $node_option,
            vmid   => $vmid_option,
            mp     => { type => 'string', pattern => 'mp\d{1,3}', optional => 1 },
            id     => $id_prop,
            source => { type => 'string', optional => 1 },
            target => { type => 'string', optional => 1 },
            ro     => { type => 'boolean', optional => 1 },
            backup => { type => 'boolean', optional => 1 },
        },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;
        return PVE::NasMount::LXC::set_mountpoint(
            $param->{vmid},
            {
                mp     => $param->{mp},
                id     => $param->{id},
                source => $param->{source},
                target => $param->{target},
                ro     => $param->{ro},
                backup => $param->{backup},
            },
        );
    },
});

__PACKAGE__->register_method({
    name        => 'lxc_delete_mountpoint',
    path        => '{node}/lxc/{vmid}/mountpoints/{mp}',
    method      => 'DELETE',
    description => "Remove a mount point (mpN) from a container.",
    protected   => 1,
    permissions => $WRITE_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => {
            node => $node_option,
            vmid => $vmid_option,
            mp   => { type => 'string', pattern => 'mp\d{1,3}' },
        },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;
        return PVE::NasMount::LXC::delete_mountpoint($param->{vmid}, $param->{mp});
    },
});

__PACKAGE__->register_method({
    name        => 'qemu_add_virtiofs',
    path        => '{node}/qemu/{vmid}/virtiofs',
    method      => 'POST',
    description => "Share a managed NAS mount with a VM as a Virtiofs filesystem.",
    protected   => 1,
    permissions => $WRITE_PERM,
    parameters  => {
        additionalProperties => 0,
        properties           => {
            node      => $node_option,
            vmid      => $vmid_option,
            id        => { type => 'string' },
            cache     => { type => 'string', enum => [qw(auto always metadata never)], optional => 1 },
            direct_io => { type => 'boolean', optional => 1 },
        },
    },
    returns => { type => 'object' },
    code    => sub {
        my ($param) = @_;
        return PVE::NasMount::QEMU::add_virtiofs(
            $param->{vmid},
            {
                id        => $param->{id},
                cache     => $param->{cache},
                direct_io => $param->{direct_io},
            },
        );
    },
});

1;

__END__

=encoding utf-8

=head1 NAME

PVE::API2::NasMount - REST API for NFS/SMB mount management

=head1 ENDPOINTS

All endpoints live below C</api2/json/nas/{node}>:

  GET    /mounts                     list definitions + runtime status
  POST   /mounts                     create definition (id, type, server, export|share, target, ...)
  PUT    /mounts/{id}                update definition
  DELETE /mounts/{id}                remove definition
  POST   /mounts/{id}/mount          mount now
  POST   /mounts/{id}/unmount        unmount now (pauses auto retry)
  POST   /discover                   list NFS exports / SMB shares
  POST   /test                       connectivity / credentials test
  POST   /reconcile                  run one retry pass

=cut
