use strict;
use warnings;
use Test::More;
use FindBin;
use File::Temp qw(tempdir);
use JSON::PP ();
use lib "$FindBin::Bin/lib";
use IFTest qw(run_app render mock_agent TOKEN $ROOT);

# What is particular to DirectAdmin: the gate's refusals, the frame page, and
# the replies of an agent that knows DirectAdmin (dev/scenarios/directadmin).

my $dir = tempdir( CLEANUP => 1 );
my $log = "$dir/argv.log";

sub commands {
    open my $fh, '<', $log or return [];
    my @c = map { JSON::PP->new->decode($_)->[1] } <$fh>;
    close $fh;
    unlink $log;
    return \@c;
}

# An agent whose every call the gate refuses, as InfraFence::DA::Agent reports it.
package DeniedAgent {
    sub new       { my ( $c, %o ) = @_; bless { n => 0, %o }, $c }
    sub installed { 1 }
    sub deadline  { }
    sub call      { $_[0]{n}++; { ok => 0, error => $_[0]{error} || 'not_allowed', message => 'refused' } }
}

# --- the gate refuses: 403, nothing else asked, no data, no action

for my $p ( { page => 'bans' }, { page => 'overview' }, { action => 'unban', ip => '203.0.113.7', confirm => 1, csrf => TOKEN } ) {
    my $agent = DeniedAgent->new;
    my $res   = run_app( agent => $agent, method => 'POST', params => $p );
    is( $res->{code}, 403, "not_allowed ($p->{page}): 403" ) if $p->{page};
    is( $res->{code}, 403, 'not_allowed (forged unban): 403' ) unless $p->{page};
    is( $res->{data}{view}, 'denied', 'denied view' );
    is( $agent->{n}, 1, 'only status was asked' );
    my $html = render($res);
    like( $html, qr/DirectAdmin did not confirm your admin session/, 'says why' );
    unlike( $html, qr/class="nav nav-tabs/, 'no tabs' );
    unlike( $html, qr/203\.0\.113\.7/, 'no data' );
}

# The gate's other refusals get the same page, each with its own reason.
for my $case (
    [ page_unprotected => qr/could not protect itself from the other processes of your account/ ],
    [ da_untrusted     => qr{The DirectAdmin program \(/usr/local/directadmin/directadmin\) is not owned by root} ],
  )
{
    my ( $code, $says ) = @$case;
    my $agent = DeniedAgent->new( error => $code );
    my $res   = run_app( agent => $agent, params => { page => 'bans' } );
    is( $res->{code}, 403, "$code: 403" );
    is( $res->{data}{view}, 'denied', "$code: denied view" );
    is( $agent->{n}, 1, "$code: only status was asked" );
    like( render($res), $says, "$code: says why" );
}

# The wrapper found no agent: the "not installed" page.
my $res = run_app( agent => DeniedAgent->new( error => 'not_installed' ) );
is( $res->{data}{view}, 'not_installed', 'agent_not_installed from the wrapper: not installed page' );

# The gate itself is missing (scripts/install.sh not run as root).
$res = run_app( agent => InfraFence::DA::Agent->new( bin => "$ROOT/dev/mock-agent", gate => "$dir/no-gate", strict_owner => 0 ) );
is( $res->{data}{status}{error}, 'gate_missing', 'gate missing' );
like( render($res), qr{Run /usr/local/directadmin/plugins/infrafence/scripts/install\.sh as root}, 'says how to fix it' );

# --- an agent that knows DirectAdmin

my $html = render( run_app( scenario => 'directadmin', params => { page => 'coexistence' } ) );
like( $html, qr/DirectAdmin Brute Force Monitor/, 'BFM listed' );
like( $html, qr/BFM&#39;s block list and settings are not changed|BFM's block list and settings are not changed/, 'BFM: what InfraFence does' );
$html = render( run_app( scenario => 'directadmin', lang => 'it', params => { page => 'coexistence' } ) );
like( $html, qr/Il Brute Force Monitor di DirectAdmin blocca/, 'BFM: translated' );

$res = run_app( scenario => 'directadmin', params => { page => 'clients' } );
my @declared = grep { $_->{source} eq 'directadmin_access_hosts' } @{ $res->{data}{clients} };
is( scalar @declared, 2, 'access hosts listed' );
$html = render($res);
like( $html, qr/DirectAdmin: MySQL access hosts/, 'access hosts labelled' );
# Agent 1.0.43 and later: the hosts of MySQL's own accounts (on DirectAdmin, the access hosts).
like( $html, qr/MySQL: hosts of the database accounts/, 'mysql_grants labelled' );
like( $html, qr/allowed in DirectAdmin as remote access hosts of a database/, 'intro names DirectAdmin' );
unlike( $html, qr/WHM/, 'no WHM on the page' );

$res = run_app( scenario => 'directadmin', params => { page => 'sites' } );
is( $res->{data}{control_panel}, 'directadmin', 'control panel' );
like( render($res), qr{/home/alice/domains/alice\.example/public_html}, 'DirectAdmin document roots' );

my $path = '/home/alice/domains/alice.example/public_html';
$res = run_app( scenario => 'directadmin', params => { page => 'sites', action => 'scan', path => $path } );
is( $res->{data}{view}, 'confirm', 'scan asks first' );
$res = run_app( scenario => 'directadmin', method => 'POST', log => $log,
    params => { page => 'sites', action => 'scan', path => $path, confirm => 1, csrf => TOKEN } );
is( $res->{code}, 303, 'scan runs' );
is_deeply( commands(), [qw(status sites scan)], 'scan: status, the sites it checks, then scan' );

$html = render( run_app( scenario => 'directadmin' ) );
like( $html, qr/DirectAdmin/, 'hosting panel named on the Overview' );
like( $html, qr/InfraFence plugin for DirectAdmin 1\.0\.0/, 'footer' );

# --- every page: links stay inside the plugin, forms post to it

for my $page (@InfraFence::DA::App::PAGES) {
    my $h = render( run_app( scenario => 'directadmin', params => { page => $page } ) );
    my @local = $h =~ /\b(?:href|action)="([^"#]*)"/g;
    my @bad   = grep { !/\A(?:index\.raw(?:\?|\z)|https:\/\/)/ } @local;
    is_deeply( \@bad, [], "$page: links to index.raw or to https sites only" );
    unlike( $h, qr/index\.cgi|cpsess|WHM/, "$page: nothing of WHM" );
}

# --- admin/index.html, the page DirectAdmin wraps in its skin

sub frame_page {
    my ($qs) = @_;
    local $ENV{QUERY_STRING} = $qs;
    my $out = `$^X $ROOT/plugin/admin/index.html`;
    return $out;
}
my $frame = frame_page('');
like( $frame, qr{<iframe id="infrafence-frame" src="index\.raw"}, 'frame of index.raw' );
like( $frame, qr{ev\.origin !== window\.location\.origin}, 'height only from the same origin' );
like( frame_page('page=bans'), qr{src="index\.raw\?page=bans"}, 'tab passed on' );
for my $evil ( 'page=bans"><script>', 'page=../x', "page=bans\nx", 'x=1&page=BANS' ) {
    like( frame_page($evil), qr{src="index\.raw"}, "odd query not passed on: $evil" );
}

# --- the page process: not dumpable before anything else, the session read once

open my $raw_fh, '<', "$ROOT/plugin/admin/index.raw" or die $!;
my $raw = do { local $/; <$raw_fh> };
close $raw_fh;
my ($code_start) = $raw =~ /\A#![^\n]*\n(?:(?:#[^\n]*)?\n)*([^\n]*)/;
is( $code_start, 'BEGIN {', 'index.raw: the BEGIN block is the first code' );
my ($begin) = $raw =~ /^(BEGIN \{.*?^\})/ms;
unlike( $begin, qr/\buse\b|InfraFence::DA::(?!NOT_DUMPABLE)/, 'the BEGIN block loads nothing but Config' );
SKIP: {
    my ($arch) = `uname -m` =~ /(\S+)/;
    skip "no prctl number for $arch", 2 unless $arch =~ /\A(?:x86_64|aarch64)\z/;
    my $probe = $begin . ' print $InfraFence::DA::NOT_DUMPABLE ? "protected" : "open", " ", ( stat "/proc/$$/status" )[4], "\n";';
    open my $ph, '-|', $^X, '-e', $probe or die $!;
    my $out = <$ph>;
    close $ph;
    my ( $state, $owner ) = split ' ', $out;
    is( $state, 'protected', 'the BEGIN block makes the process not dumpable (PR_GET_DUMPABLE 0)' );
    is( $owner, 0, 'its /proc files are then root\'s' );
}

my %env = ( SESSION_ID => 'TestSession0001', SESSION_KEY => 'TestSessionKey0001', USERNAME => 'admin', LANGUAGE => 'en' );
my $req = InfraFence::DA::CGI::read_request( \%env, undef );
InfraFence::DA::CGI::scrub_session( \%env );
ok( !exists $env{SESSION_ID} && !exists $env{SESSION_KEY}, 'scrub_session removes the session from the environment' );
is( $env{USERNAME}, 'admin', 'and keeps the rest' );
is( $req->{session}{SESSION_KEY}, 'TestSessionKey0001', 'the request keeps it for the gate' );
open my $cgi_fh, '<', "$ROOT/plugin/lib/InfraFence/DA/CGI.pm" or die $!;
my $cgi = do { local $/; <$cgi_fh> };
my ($main) = $cgi =~ /^sub main \{\n(.*?)^\}/ms;
my @statements = grep { /\S/ && !/\A\s*#/ } split /\n/, $main;
is_deeply( [ @statements[ 0, 1 ] ], [ '    my $request = read_request( \%ENV, \*STDIN );', '    scrub_session( \%ENV );' ],
    'main scrubs %ENV right after reading the request' );

done_testing;
