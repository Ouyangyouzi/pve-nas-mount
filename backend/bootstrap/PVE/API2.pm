package PVE::NasMount::API2Bootstrap;

# pve-nas-mount bootstrap for PVE::API2.
#
# This file is installed into perl's sitelib
# (e.g. /usr/local/share/perl/5.40.1/PVE/API2.pm), which is searched BEFORE
# the vendor library /usr/share/perl5. It loads the stock PVE::API2 from
# /usr/share/perl5 and then registers the plugin subclass at /nas.
#
# Because /usr/share/perl5/PVE/API2.pm is never modified, upgrades of
# pve-manager cannot remove the registration.
#
# This file is part of pve-nas-mount, licensed under AGPL-3.0-or-later.

use strict;
use warnings;

my $STOCK_API2 = '/usr/share/perl5/PVE/API2.pm';

die "pve-nas-mount: stock API module $STOCK_API2 not found\n" if !-f $STOCK_API2;

require $STOCK_API2;
require PVE::API2::NasMount;

package PVE::API2;

PVE::API2->register_method({
    subclass => 'PVE::API2::NasMount',
    path     => 'nas',
});

1;
