package PVE::RESTHandler;
use strict;
use warnings;
our @REGISTERED;
sub register_method {
    my ($self, $info) = @_;
    push @REGISTERED, [$self, $info] if ref($self);
    return;
}
1;
