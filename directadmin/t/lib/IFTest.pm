package IFTest;

# Shared setup for the tests and for dev/render: builds the controller with
# the mock agent and renders its response with the plugin's own templates and
# the copy of Template Toolkit the release carries (packaging/vendor-tt.sh;
# the test image puts it in /opt/infrafence-tt/lib).

use strict;
use warnings;

use Cwd qw(abs_path);
use File::Basename qw(dirname);
use Time::Local qw(timegm);

our $ROOT;
our $TT_LIB;
BEGIN {
    $ROOT   = abs_path( dirname(__FILE__) . '/../..' );
    $TT_LIB = $ENV{IFN_TT_LIB} || '/opt/infrafence-tt/lib';
}
use lib "$ROOT/plugin/lib";
use lib $TT_LIB;

use InfraFence::DA::Agent ();
use InfraFence::DA::App   ();
use InfraFence::DA::CGI   ();
use InfraFence::DA::I18n  ();

use Exporter 'import';
our @EXPORT_OK = qw(make_app run_app render mock_agent i18n $ROOT NOW TOKEN);

use constant NOW   => timegm( 0, 1, 12, 16, 9, 2026 );    # 2026-10-16 12:01:00 UTC, as dev/mock-agent
# The form token of the test session (InfraFence::DA::CGI::session_token).
use constant TOKEN => InfraFence::DA::CGI::session_token( 'TestSession0001', 'TestSessionKey0001' );

sub mock_agent {
    my (%o) = @_;
    my %env = ( MOCK_AGENT_SCENARIO => $o{scenario} || 'default' );
    $env{MOCK_AGENT_LOG}   = $o{log}   if $o{log};
    $env{MOCK_AGENT_FAULT} = $o{fault} if $o{fault};
    $env{MOCK_AGENT_MAP}   = $o{map}   if $o{map};
    $env{MOCK_AGENT_SCORE} = $o{score} if $o{score};
    $env{MOCK_AGENT_GATE}   = $o{gate}   if $o{gate};
    $env{MOCK_AGENT_REFUSE} = $o{refuse} if $o{refuse};
    $env{MOCK_AGENT_ACCESS} = $o{access} if $o{access};
    $env{MOCK_AGENT_PLUGIN_LATEST} = $o{plugin_latest} if defined $o{plugin_latest};
    return InfraFence::DA::Agent->new(
        bin          => exists $o{bin} ? $o{bin} : "$ROOT/dev/mock-agent",
        gate         => $o{gate_bin},
        strict_owner => $o{strict_owner} || 0,
        timeout      => $o{timeout} || 10,
        env          => \%env,
    );
}

sub i18n {
    my ($lang) = @_;
    return InfraFence::DA::I18n->new( dir => "$ROOT/plugin/locale", lang => $lang || 'en', now => sub { NOW } );
}

# make_app(params => {...}, method => 'POST', scenario => 'empty', lang => 'it',
#          map => 'stale', score => 'old', prefs => InfraFence::DA::Prefs->new(...), ...)
sub make_app {
    my (%o) = @_;
    return InfraFence::DA::App->new(
        agent    => $o{agent} || mock_agent(%o),
        i18n     => i18n( $o{lang} ),
        map_dir  => "$ROOT/plugin/map",
        da_lang  => exists $o{da_lang} ? $o{da_lang} : ( $o{lang} || 'en' ),
        ( $o{prefs} ? ( prefs => $o{prefs} ) : () ),
        request => {
            method  => $o{method} || 'GET',
            params  => $o{params} || {},
            token   => exists $o{token} ? $o{token} : TOKEN,
            actor   => exists $o{actor} ? $o{actor} : 'admin',
            host    => exists $o{host} ? $o{host} : 'host07.hosting.example:2222',
            port    => $o{port},
            origin  => $o{origin},
            referer => exists $o{referer} ? $o{referer} : 'https://host07.hosting.example:2222/CMD_PLUGINS_ADMIN/infrafence/index.raw',
        },
    );
}

sub run_app { make_app(@_)->run }

sub render {
    my ($res) = @_;
    return InfraFence::DA::CGI::render( $res, "$ROOT/plugin/templates" );
}

1;
