package InfraFence::DA::CGI;

# The glue between DirectAdmin and the controller: reads the request from the
# environment DirectAdmin gives a plugin page, runs InfraFence::DA::App and
# prints the result as a RAW-mode response (status line, headers, then a
# whole HTML page rendered with Template Toolkit from templates/).
#
# DirectAdmin runs the admin page (admin/index.raw) as the UNIX account of
# the admin who is logged in, never as root. Every agent command goes
# through the setuid gate (exec/gate.c), which checks again that the caller
# is a DirectAdmin admin with a live session before anything runs as root.
#
# What DirectAdmin passes (https://docs.directadmin.com/developer/plugins/):
#   QUERY_STRING, POST (the url-encoded body, or "stdin=true" with the body
#   on stdin when the URL asks for pipe_post), REQUEST_METHOD, USERNAME,
#   SESSION_ID, SESSION_KEY, LANGUAGE, SKIN_NAME, REMOTE_ADDR, and the
#   HTTP_* headers when present.

use strict;
use warnings;

use Digest::SHA ();

use InfraFence::DA::Agent ();
use InfraFence::DA::App   ();
use InfraFence::DA::I18n  ();
use InfraFence::DA::Prefs ();

# The plugin's directory, from this file's place in it (lib/InfraFence/DA/).
our $PLUGIN_DIR = do {
    my $d = __FILE__;
    $d =~ s{/lib/InfraFence/DA/CGI\.pm\z}{} ? $d : '/usr/local/directadmin/plugins/infrafence';
};

use constant MAX_BODY => 64 * 1024;

sub main {
    my $request = read_request( \%ENV, \*STDIN );
    # The session goes to the gate only (InfraFence::DA::Agent passes it to
    # the gate's environment and to nothing else), never to another child.
    scrub_session( \%ENV );

    # DirectAdmin serves admin/ pages to admins only; the page also runs as
    # the account DirectAdmin names, or not at all. The gate checks the
    # admin list and the session again, as root, before any command.
    unless ( _same_user( $request->{actor} ) ) {
        _print_headers( 403, 'text/plain' );
        print "Access denied. InfraFence requires a DirectAdmin admin session.\n";
        return 0;
    }

    # The language chosen in the plugin by this admin, else DirectAdmin's own.
    my $prefs   = InfraFence::DA::Prefs->new;
    my $da_lang = $request->{lang};
    my $chosen  = $prefs->lang( $request->{actor} );
    my $i18n    = InfraFence::DA::I18n->new(
        dir  => "$PLUGIN_DIR/locale",
        lang => defined $chosen ? $chosen : $da_lang,
    );
    my $app = InfraFence::DA::App->new(
        agent   => InfraFence::DA::Agent->new( session => $request->{session} ),
        i18n    => $i18n,
        request => $request,
        prefs   => $prefs,
        da_lang => $da_lang,
        map_dir => "$PLUGIN_DIR/map",
    );
    my $res = $app->run;

    if ( $res->{location} ) {
        _print_headers( $res->{code}, undef, $res->{location} );
        return 0;
    }

    my $html = render($res);
    _print_headers( $res->{code}, 'text/html; charset=utf-8' );
    print $html;
    return 0;
}

# The page's HTML, from templates/ with the plugin's own copy of Template
# Toolkit (lib/Template*, pure Perl).
sub render {
    my ( $res, $dir ) = @_;
    require Template::Config;
    $Template::Config::STASH = 'Template::Stash';
    require Template;
    my $tt = Template->new(
        INCLUDE_PATH => [ $dir || "$PLUGIN_DIR/templates" ],
        STRICT       => 0,
        ABSOLUTE     => 0,
        RELATIVE     => 0,
    ) or die Template->error . "\n";
    my $out = '';
    $tt->process( $res->{template}, { data => $res->{data} }, \$out ) or die $tt->error . "\n";
    return $out;
}

# Removes DirectAdmin's session from the environment once read. (The copy
# the kernel shows in /proc/<pid>/environ stays, but admin/index.raw made the
# process not dumpable first: only root can read it.)
sub scrub_session {
    my ($env) = @_;
    delete @{$env}{qw(SESSION_ID SESSION_KEY)};
}

# The page runs as the UNIX account of the admin DirectAdmin names.
sub _same_user {
    my ($user) = @_;
    return 0 unless defined $user && length $user;
    my $name = getpwuid($<);
    return defined $name && $name eq $user && $< != 0 ? 1 : 0;
}

my %REASON = ( 200 => 'OK', 303 => 'See Other', 400 => 'Bad Request', 403 => 'Forbidden', 500 => 'Internal Server Error' );

# RAW mode: DirectAdmin sends what the script prints as the HTTP response, so
# it starts with the status line.
sub _print_headers {
    my ( $code, $type, $location ) = @_;
    $code ||= 200;
    print "HTTP/1.1 $code " . ( $REASON{$code} || 'OK' ) . "\r\n";
    print "Location: $location\r\n" if $location;
    print "Content-Type: $type\r\n" if $type;
    print "Cache-Control: no-store\r\n";
    print "X-Content-Type-Options: nosniff\r\n";
    print "Referrer-Policy: same-origin\r\n";
    # Shown only inside DirectAdmin's own page (admin/index.html), never framed by another site.
    print "X-Frame-Options: SAMEORIGIN\r\n";
    print "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self'; form-action 'self'; frame-ancestors 'self'; base-uri 'none'\r\n";
    print "\r\n";
}

# The form token of this DirectAdmin session: an HMAC of the session id keyed
# with the session key, which only the logged-in browser and DirectAdmin
# hold. Nothing is stored; another site can neither read nor compute it.
sub session_token {
    my ( $id, $key ) = @_;
    return undef unless defined $id && $id =~ /\A[A-Za-z0-9]{8,128}\z/ && defined $key && length $key >= 8;
    return Digest::SHA::hmac_sha256_hex( "infrafence-da-csrf\0$id", $key );
}

# Builds the request hash the controller expects from DirectAdmin's environment.
sub read_request {
    my ( $env, $in ) = @_;
    my $post   = $env->{POST};
    my $method = uc( $env->{REQUEST_METHOD} || ( defined $post ? 'POST' : 'GET' ) );

    my %params;
    _parse_into( \%params, $env->{QUERY_STRING} );

    if ( $method eq 'POST' ) {
        my $body;
        if ( defined $post && $post ne 'stdin=true' ) {
            $body = $post if length $post <= MAX_BODY;
        }
        else {
            # pipe_post, or a plain CGI request: the body is on stdin.
            my $len  = $env->{CONTENT_LENGTH} || 0;
            my $type = lc( $env->{CONTENT_TYPE} || 'application/x-www-form-urlencoded' );
            if ( $len =~ /\A\d+\z/ && $len > 0 && $len <= MAX_BODY && index( $type, 'application/x-www-form-urlencoded' ) == 0 ) {
                $body = '';
                while ( length $body < $len ) {
                    my $n = read $in, $body, $len - length $body, length $body;
                    last unless $n;
                }
            }
        }
        # Fields in the body take precedence over the query string.
        my %form;
        _parse_into( \%form, $body );
        @params{ keys %form } = values %form;
    }

    my %session = map { defined $env->{$_} ? ( $_ => $env->{$_} ) : () } qw(USERNAME SESSION_ID SESSION_KEY);
    return {
        method  => $method,
        params  => \%params,
        token   => session_token( $env->{SESSION_ID}, $env->{SESSION_KEY} ),
        actor   => $env->{USERNAME},
        lang    => $env->{LANGUAGE},
        session => \%session,
        host    => $env->{HTTP_HOST},
        port    => $env->{SERVER_PORT},
        origin  => $env->{HTTP_ORIGIN},
        referer => $env->{HTTP_REFERER},
    };
}

# application/x-www-form-urlencoded; the first value of a repeated field wins.
sub _parse_into {
    my ( $into, $qs ) = @_;
    return unless defined $qs && length $qs;
    for my $pair ( split /[&;]/, $qs ) {
        next unless length $pair;
        my ( $k, $v ) = split /=/, $pair, 2;
        $v = '' unless defined $v;
        for ( $k, $v ) {
            tr/+/ /;
            s/%([0-9A-Fa-f]{2})/chr hex $1/ge;
        }
        next if length $k > 32 || exists $into->{$k};
        $into->{$k} = $v;
    }
}

1;
