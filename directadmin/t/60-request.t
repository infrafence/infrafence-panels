use strict;
use warnings;
use Test::More;
use FindBin;
use lib "$FindBin::Bin/lib";
use IFTest ();
use InfraFence::DA::CGI ();

sub req {
    my ( $env, $body ) = @_;
    $body = '' unless defined $body;
    open my $in, '<', \$body or die;
    return InfraFence::DA::CGI::read_request( { %$env, CONTENT_LENGTH => length $body }, $in );
}

# DirectAdmin passes the query string, the user and the session in the environment.
my %da = ( USERNAME => 'admin', SESSION_ID => 'Sess0001', SESSION_KEY => 'SessionKey0001', LANGUAGE => 'it', HTTP_HOST => 'h:2222' );
my $r = req( { %da, REQUEST_METHOD => 'GET', QUERY_STRING => 'page=bans&ip=2001%3Adb8%3A%3A1&note=a+b&page=x' } );
is( $r->{method}, 'GET' );
is( $r->{params}{page}, 'bans', 'first value wins' );
is( $r->{params}{ip}, '2001:db8::1', 'percent decoding' );
is( $r->{params}{note}, 'a b', 'plus is space' );
is( $r->{token}, InfraFence::DA::CGI::session_token( 'Sess0001', 'SessionKey0001' ), 'token from the session' );
like( $r->{token}, qr/\A[0-9a-f]{64}\z/, 'token is an HMAC' );
isnt( $r->{token}, InfraFence::DA::CGI::session_token( 'Sess0002', 'SessionKey0001' ), 'another session, another token' );
isnt( $r->{token}, InfraFence::DA::CGI::session_token( 'Sess0001', 'SessionKey0002' ), 'another key, another token' );
is( $r->{actor}, 'admin', 'actor' );
is( $r->{lang}, 'it', 'DirectAdmin language' );
is_deeply( $r->{session}, { USERNAME => 'admin', SESSION_ID => 'Sess0001', SESSION_KEY => 'SessionKey0001' }, 'session for the gate' );
is( $r->{host}, 'h:2222', 'host' );

# DirectAdmin gives the body in POST, without REQUEST_METHOD on some releases.
$r = req( { %da, QUERY_STRING => 'page=bans&action=x', POST => 'action=unban&ip=192.0.2.1&confirm=1&csrf=abc%2B' } );
is( $r->{method}, 'POST', 'POST in the environment is a POST' );
is( $r->{params}{action}, 'unban', 'body wins over query' );
is( $r->{params}{csrf}, 'abc+', 'csrf' );
is( $r->{params}{page}, 'bans', 'query kept' );

# pipe_post: POST=stdin=true and the body on stdin.
$r = req( { %da, REQUEST_METHOD => 'POST', POST => 'stdin=true' }, 'action=allow&ip=192.0.2.9' );
is( $r->{params}{action}, 'allow', 'body from stdin' );
ok( !exists $r->{params}{stdin}, 'the marker is not a field' );

$r = req( { %da, REQUEST_METHOD => 'POST', CONTENT_TYPE => 'multipart/form-data' }, 'action=unban' );
ok( !exists $r->{params}{action}, 'other content types ignored' );

$r = req( { %da, REQUEST_METHOD => 'POST', CONTENT_TYPE => 'application/x-www-form-urlencoded' }, 'a=' . ( 'x' x 70000 ) );
ok( !exists $r->{params}{a}, 'oversized body ignored' );
$r = req( { %da, POST => 'a=' . ( 'x' x 70000 ) } );
ok( !exists $r->{params}{a}, 'oversized POST ignored' );

# No session: no token, so no change can be confirmed.
$r = req( { USERNAME => 'admin', REQUEST_METHOD => 'GET' } );
ok( !defined $r->{token}, 'no session, no token' );
ok( !defined InfraFence::DA::CGI::session_token( '../x', 'SessionKey0001' ), 'odd session id refused' );
ok( !defined InfraFence::DA::CGI::session_token( 'Sess0001', 'short' ), 'short key refused' );

done_testing;
