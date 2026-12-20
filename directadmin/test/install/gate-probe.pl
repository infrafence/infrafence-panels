#!/usr/bin/perl
# Test helper, run by the fake DirectAdmin as a plugin page would be: makes
# itself not dumpable as admin/index.raw does (unless PROBE_DUMPABLE=1), then
# runs the gate as its child with the arguments in PROBE (split on spaces)
# and exits with its status. PROBE_SIGNALS=1 first ignores SIGINT and blocks
# SIGUSR1, PROBE_CLOSE_STDIN=1 closes stdin, PROBE_EXTRA_FD=1 leaves a file
# open across exec, PROBE_SLEEP=N waits N seconds before running the gate.
BEGIN {
    unless ( $ENV{PROBE_DUMPABLE} ) {
        require Config;
        my %prctl = ( x86_64 => 157, aarch64 => 167 );
        my ($arch) = $Config::Config{archname} =~ /\A([^-]+)/;
        syscall( $prctl{$arch}, 4, 0, 0, 0, 0 ) == 0 or die "prctl failed\n";
    }
}
use strict;
use warnings;
use POSIX ();

my $gate = '/usr/local/libexec/infrafence-da/infrafence-gate';
my @args = split ' ', ( defined $ENV{PROBE} ? $ENV{PROBE} : '' );
sleep $ENV{PROBE_SLEEP} if $ENV{PROBE_SLEEP};
if ( $ENV{PROBE_SIGNALS} ) {
    $SIG{INT} = 'IGNORE';
    POSIX::sigprocmask( POSIX::SIG_BLOCK(), POSIX::SigSet->new( POSIX::SIGUSR1() ) );
}
my $extra;
if ( $ENV{PROBE_EXTRA_FD} ) {
    $^F = 1000;    # not close-on-exec
    open $extra, '<', '/etc/hostname' or die $!;
}
my $pid = fork;
die "fork: $!\n" unless defined $pid;
if ( $pid == 0 ) {
    close STDIN if $ENV{PROBE_CLOSE_STDIN};
    { exec {$gate} $gate, @args }
    POSIX::_exit(127);
}
waitpid $pid, 0;
exit( $? >> 8 );
