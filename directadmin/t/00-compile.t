use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use IFTest qw($ROOT);

for my $m (qw(Util Validate Agent I18n Map Prefs Score App CGI)) {
    require_ok("InfraFence::DA::$m");
}

for my $script ( "$ROOT/plugin/admin/index.raw", "$ROOT/plugin/admin/index.html", "$ROOT/dev/mock-agent", "$ROOT/dev/render" ) {
    my $out = `$^X -I$ROOT/plugin/lib -c $script 2>&1`;
    is( $?, 0, "perl -c $script" ) or diag $out;
}

# DirectAdmin runs the pages by their shebang; both are executable.
for my $page (qw(index.raw index.html)) {
    ok( -x "$ROOT/plugin/admin/$page", "admin/$page is executable" );
    open my $fh, '<', "$ROOT/plugin/admin/$page" or die $!;
    is( scalar <$fh>, "#!/usr/bin/perl\n", "admin/$page: system perl" );
}

my $out = `bash -n $ROOT/plugin/exec/infrafence-panel 2>&1`;
is( $?, 0, 'bash -n exec/infrafence-panel' ) or diag $out;

open my $fh, '<', "$ROOT/VERSION" or die $!;
chomp( my $v = <$fh> );
is( $InfraFence::DA::App::VERSION, $v, 'App::VERSION matches VERSION' );

# DirectAdmin's Plugin Manager reads the version from plugin.conf.
open $fh, '<', "$ROOT/plugin/plugin.conf" or die $!;
my %conf = map { /\A([a-z_]+)=(.*)\z/ ? ( $1 => $2 ) : () } map { chomp; $_ } <$fh>;
is( $conf{version}, $v, 'plugin.conf version matches VERSION' );
is( $conf{id}, 'infrafence', 'plugin.conf id' );
ok( !exists $conf{admin_run_as}, 'plugin.conf: the pages run as the admin, never as root' );

# install.sh checks for every module the plugin and its copy of Template
# Toolkit load at start (on the RHEL family several are separate packages):
# a module added to the code must be added to PERL_MODULES too.
open $fh, '<', "$ROOT/plugin/scripts/common.sh" or die $!;
my ($list) = map { /\APERL_MODULES="([^"]*)"/ ? $1 : () } <$fh>;
my %checked = map { $_ => 1 } split ' ', $list;
my @sources = ( "$ROOT/plugin/admin/index.raw", glob("$ROOT/plugin/lib/InfraFence/DA/*.pm") );
require Template;
my $tt = $INC{'Template.pm'};
( my $tt_lib = $tt ) =~ s{/Template\.pm\z}{};
push @sources, "$tt_lib/Template.pm", glob("$tt_lib/Template/*.pm");
my %used;
for my $file (@sources) {
    open my $src, '<', $file or die "$file: $!";
    while (<$src>) {
        last if /\A__END__/;
        # `use` at the start of a line, and Template's top-level requires;
        # requires inside subs are for options the plugin does not set.
        $used{$1} = $file if /\A\s*use\s+([A-Za-z][\w:]*)/;
    }
}
my @missing = sort grep {
    !$checked{$_} && !/\A(?:InfraFence::|Template\b|strict\z|warnings\z|utf8\z|vars\z|parent\z)/
} keys %used;
is_deeply( \@missing, [], 'PERL_MODULES lists every module the plugin loads' )
    or diag join "\n", map {"$_ ($used{$_})"} @missing;

done_testing;
